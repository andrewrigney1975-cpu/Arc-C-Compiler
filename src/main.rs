use arccc::{gpu::*, prims::*};
use std::time::Instant;

fn main() {
    let r = match std::env::args().nth(1).as_deref() {
        Some("bench") => bench(),
        _ => {
            eprintln!("arccc: compilation is not implemented yet (milestone 0)\nusage: arccc bench");
            std::process::exit(2);
        }
    };
    if let Err(e) = r {
        eprintln!("arccc: {e}");
        std::process::exit(1);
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
