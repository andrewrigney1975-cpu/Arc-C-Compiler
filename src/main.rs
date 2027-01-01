use arccc::{compile::*, gpu::{Error, Gpu, Result, State, StatusBlock}, prims::*};
use std::time::Instant;

const USAGE: &str = "usage: arccc FILE.c... [-o OUT.exe] [-I DIR]... [-D NAME[=VALUE]]... [-nostdinc] [-std=c99|c11|c17|c23] [--time]
       arccc -E FILE.c... [-o OUT] print the preprocessed tokens
       arccc --tokens FILE.c...   print the token table
       arccc bench                time the GPU primitives";

fn main() {
    std::process::exit(match run(std::env::args().skip(1).collect()) {
        Ok(code) => code,
        Err(e) => { eprintln!("arccc: {e}"); 1 }
    });
}

fn run(mut args: Vec<String>) -> std::result::Result<i32, Box<dyn std::error::Error>> {
    if args.first().is_some_and(|a| a == "bench") {
        bench()?;
        return Ok(0);
    }
    let dump = args.first().is_some_and(|a| a == "--tokens");
    if dump { args.remove(0); }
    let mut out = None;
    let mut files = vec![];
    let mut time = false;
    let mut only_preprocess = false;
    let mut options = Options::default();
    let mut it = args.into_iter();
    while let Some(a) = it.next() {
        match a.as_str() {
            "-o" => out = Some(it.next().ok_or("-o needs a file name")?),
            "--time" => time = true,
            "-nostdinc" => options.no_builtin_headers = true,
            "-E" => only_preprocess = true,
            _ if a.starts_with("-std=") => options.std = Std::named(&a[5..]).ok_or(format!("unknown C version in {a}\n{USAGE}"))?,
            _ if a.starts_with("-I") || a.starts_with("-D") => {
                let value = if a.len() > 2 { a[2..].to_owned() } else { it.next().ok_or(format!("{a} needs a value"))? };
                if a.starts_with("-I") { options.include_dirs.push(value.into()) } else { options.defines.push(value) }
            }
            _ if a.starts_with('-') => return Err(format!("unknown option {a}\n{USAGE}").into()),
            _ => files.push(a),
        }
    }
    if files.is_empty() { return Err(format!("no input files\n{USAGE}").into()); }
    let sources = files.into_iter()
        .map(|name| std::fs::read(&name).map(|bytes| Source { bytes, name: name.clone() }).map_err(|e| format!("{name}: {e}")))
        .collect::<std::result::Result<Vec<_>, _>>()?;
    let total: usize = sources.iter().map(|s| s.bytes.len() + 2).sum();
    if total > MAX_SOURCE { return Err(format!("input is {total} bytes; the limit is {MAX_SOURCE}").into()); }

    let compiler = Compiler::new()?;
    compiler.set_profiling(time);
    if dump {
        let mut text = String::new();
        for t in compiler.tokens(&sources, options.std)? { text += &format!("{} {} {}\n", t.kind, t.pos, t.len); }
        print!("{text}");
        return Ok(0);
    }
    if only_preprocess {
        return Ok(match (compiler.preprocess(&sources, &options)?, out) {
            (Ok(text), None) => { std::io::Write::write_all(&mut std::io::stdout(), &text)?; 0 }
            (Ok(text), Some(path)) => { std::fs::write(&path, text).map_err(|e| format!("{path}: {e}"))?; 0 }
            (Err(text), _) => { eprint!("{text}"); 1 }
        });
    }
    match compiler.compile_with(&sources, &options)? {
        Outcome::Executable(bytes) => {
            let path = out.map(Into::into).unwrap_or_else(|| std::path::Path::new(&sources[0].name).with_extension("exe"));
            std::fs::write(&path, bytes).map_err(|e| format!("{}: {e}", path.display()))?;
            Ok(0)
        }
        Outcome::Errors(text) => { eprint!("{text}"); Ok(1) }
    }
}

fn best_ms(mut f: impl FnMut() -> Result<()>) -> Result<f64> {
    let mut best = f64::MAX;
    for _ in 0..8 {
        let t = Instant::now();
        f()?;
        best = best.min(t.elapsed().as_secs_f64() * 1e3);
    }
    Ok(best)
}

/// Wall time from submit to completion, best of 8, excluding transfers.
fn bench() -> Result<()> {
    let t = Instant::now();
    let gpu = Gpu::new()?;
    println!("startup {:.1} ms", t.elapsed().as_secs_f64() * 1e3);
    println!("{:>10} {:>12} {:>12} {:>12}   (ms; G items/s)", "items", "scan", "compact", "sort 32-bit");
    for n in [1usize << 10, 1 << 20, 1 << 26] {
        let mut x = 1u32;
        let data: Vec<u32> = (0..n).map(|_| { x ^= x << 13; x ^= x >> 17; x ^= x << 5; x }).collect();
        let flags: Vec<u32> = data.iter().map(|v| v >> 31).collect();
        let (a, f, out) = (gpu.upload(&data)?, gpu.upload(&flags)?, gpu.alloc(n)?);
        let st = StatusBlock::new(&gpu)?;
        let hist = Sort::hist_len(n) as u32;
        let slots = [(0, n as u32, n as u32), (1, 0, n as u32), (2, 0, hist)];
        let (scan, compact, sort) = (Scan::new(&gpu, n)?, Compact::new(&gpu, n)?, Sort::new(&gpu, n, 2)?);
        let mut row = format!("{n:>10}");
        for which in 0..3 {
            let mut r = gpu.recorder()?;
            match which {
                0 => { scan.size(&mut r, &st, 0, 3)?; scan.record(&mut r, &st, 0, 3, &a, &out)?; }
                1 => compact.record(&mut r, &st, 0, 1, &a, &f, &out)?,
                // Digits are re-read from sorted data after the first run; the work done is the same,
                // but scatter locality is better, so upload fresh keys each time below.
                _ => sort.record(&mut r, &st, 0, 3, &a, &out, 32)?,
            }
            let c = r.finish()?;
            let mut best = f64::MAX;
            if which == 2 {
                for _ in 0..8 {
                    gpu.write(&a, &data)?;
                    st.reset(&gpu, &slots)?;
                    let t = Instant::now();
                    c.run()?;
                    best = best.min(t.elapsed().as_secs_f64() * 1e3);
                }
            } else {
                st.reset(&gpu, &slots)?;
                best = best_ms(|| c.run())?;
            }
            let s = st.read(&gpu)?;
            if s.state != State::Ok { return Err(Error::Pipeline(s)); }
            row += &format!(" {best:>6.2};{:>5.2}", n as f64 / best / 1e6);
        }
        println!("{row}");
    }
    Ok(())
}
