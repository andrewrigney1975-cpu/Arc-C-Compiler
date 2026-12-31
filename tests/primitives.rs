//! Compares every GPU primitive with a simple CPU reference.
use arccc::{args, gpu::*, prims::*};
use std::time::Instant;

const EDGE: &[usize] = &[0, 1, 2, 15, 16, 17, 255, 256, 257, 4095, 4096, 4097, 8191, 8192, 8193, 1_000_003];
const LARGE: usize = 1 << 26;

fn random(n: usize, seed: u32) -> Vec<u32> {
    let mut x = seed | 1;
    (0..n).map(|_| { x ^= x << 13; x ^= x >> 17; x ^= x << 5; x }).collect()
}

// Reports the first difference instead of printing millions of numbers.
fn same(what: &str, got: &[u32], want: &[u32]) {
    assert_eq!(got.len(), want.len(), "{what}: length");
    if let Some(i) = (0..got.len()).find(|&i| got[i] != want[i]) {
        panic!("{what}: item {i} of {}: got {}, want {}", got.len(), got[i], want[i]);
    }
}

fn scan_case(gpu: &Gpu, n: usize, in_place: bool) {
    let data: Vec<u32> = random(n, 7).iter().map(|v| v & 15).collect();
    let input = gpu.upload(&data).unwrap();
    let output = gpu.alloc(n).unwrap();
    let out = if in_place { &input } else { &output };
    let st = StatusBlock::new(gpu).unwrap();
    st.reset(gpu, &[(0, n as u32, n as u32), (1, 99, 0)]).unwrap();
    let scan = Scan::new(gpu, n).unwrap();
    let mut r = gpu.recorder().unwrap();
    scan.size(&mut r, &st, 0, 1).unwrap();
    scan.record(&mut r, &st, 0, 1, &input, out).unwrap();
    r.finish().unwrap().run().unwrap();
    let mut sum = 0u32;
    let want: Vec<u32> = data.iter().map(|v| { let s = sum; sum = sum.wrapping_add(*v); s }).collect();
    same(&format!("scan n={n}"), &gpu.read(out, n).unwrap(), &want);
    let s = st.read(gpu).unwrap();
    assert_eq!((s.state, s.count[1]), (State::Ok, sum), "scan total n={n}");
}

#[test]
fn scan_matches_cpu() {
    let gpu = Gpu::new().unwrap();
    for &n in EDGE { scan_case(&gpu, n, false); scan_case(&gpu, n, true); }
    scan_case(&gpu, 4096 * 4096 + 1, false); // first size with two top-level blocks
    scan_case(&gpu, LARGE, false);
}

#[test]
fn compact_matches_cpu() {
    let gpu = Gpu::new().unwrap();
    for &n in EDGE.iter().chain(&[LARGE]) {
        let vals = random(n, 3);
        let flags: Vec<u32> = random(n, 5).iter().map(|v| (v % 3 == 0) as u32).collect();
        let (v, f, out) = (gpu.upload(&vals).unwrap(), gpu.upload(&flags).unwrap(), gpu.alloc(n).unwrap());
        let st = StatusBlock::new(&gpu).unwrap();
        st.reset(&gpu, &[(0, n as u32, n as u32), (1, 0, n as u32)]).unwrap();
        let c = Compact::new(&gpu, n).unwrap();
        let mut r = gpu.recorder().unwrap();
        c.record(&mut r, &st, 0, 1, &v, &f, &out).unwrap();
        r.finish().unwrap().run().unwrap();
        let want: Vec<u32> = vals.iter().zip(&flags).filter(|(_, f)| **f == 1).map(|(v, _)| *v).collect();
        let s = st.read(&gpu).unwrap();
        assert_eq!((s.state, s.count[1] as usize), (State::Ok, want.len()));
        same(&format!("compact n={n}"), &gpu.read(&out, want.len()).unwrap(), &want);
    }
}

fn sort_case(gpu: &Gpu, name: &str, keys: &[u32], bits: u32) {
    let n = keys.len();
    let index: Vec<u32> = (0..n as u32).collect();
    let (k, v) = (gpu.upload(keys).unwrap(), gpu.upload(&index).unwrap());
    let st = StatusBlock::new(gpu).unwrap();
    st.reset(gpu, &[(0, n as u32, n as u32), (2, 0, Sort::hist_len(n) as u32)]).unwrap();
    let sort = Sort::new(gpu, n, 2).unwrap();
    let mut r = gpu.recorder().unwrap();
    sort.record(&mut r, &st, 0, 3, &k, &v, bits).unwrap();
    r.finish().unwrap().run().unwrap();
    assert_eq!(st.read(gpu).unwrap().state, State::Ok);
    // Sorting (key, original index) checks stability as well as order.
    let mask = if bits == 32 { u32::MAX } else { 0xffff };
    let mut want = index;
    want.sort_by_key(|&i| keys[i as usize] & mask);
    same(&format!("sort {name} n={n} values"), &gpu.read(&v, n).unwrap(), &want);
    let want: Vec<u32> = want.iter().map(|&i| keys[i as usize]).collect();
    same(&format!("sort {name} n={n} keys"), &gpu.read(&k, n).unwrap(), &want);
}

#[test]
fn sort_matches_cpu_and_is_stable() {
    let gpu = Gpu::new().unwrap();
    for &n in EDGE { sort_case(&gpu, "random", &random(n, 11), 32); }
    let n = 300_001;
    sort_case(&gpu, "low 16 bits", &random(n, 13), 16);
    sort_case(&gpu, "all equal", &vec![42; n], 32);
    sort_case(&gpu, "all ones", &vec![u32::MAX; n], 32);
    sort_case(&gpu, "few keys", &random(n, 17).iter().map(|v| v % 5).collect::<Vec<_>>(), 32);
    sort_case(&gpu, "descending", &(0..n as u32).rev().collect::<Vec<_>>(), 32);
    sort_case(&gpu, "random", &random(LARGE, 19), 32);
}

#[test]
fn overflow_stops_the_pipeline_and_the_host_recovers() {
    let gpu = Gpu::new().unwrap();
    let n = 100_000usize;
    let vals = random(n, 23);
    let (v, f) = (gpu.upload(&vals).unwrap(), gpu.upload(&vec![1; n]).unwrap());
    let c = Compact::new(&gpu, n).unwrap();
    let mut caps = [0u32; SLOTS];
    caps[0] = n as u32;
    caps[1] = 10; // far too small
    let mut tries = 0;
    let (s, out) = run_growing(&mut caps, |caps| {
        tries += 1;
        let guard = 1000;
        let out = gpu.upload(&vec![0xdead_beef; caps[1] as usize + guard])?;
        let st = StatusBlock::new(&gpu)?;
        st.reset(&gpu, &[(0, n as u32, caps[0]), (1, 0, caps[1])])?;
        let mut r = gpu.recorder()?;
        c.record(&mut r, &st, 0, 1, &v, &f, &out)?;
        // A pass after the failure must also do nothing.
        c.record(&mut r, &st, 0, 1, &v, &f, &out)?;
        r.finish()?.run()?;
        let s = st.read(&gpu)?;
        let all = gpu.read(&out, out.len())?;
        let written = if s.state == State::Ok { n } else { 0 };
        assert!(all[written..].iter().all(|x| *x == 0xdead_beef), "wrote past capacity");
        Ok((s, all))
    }).unwrap();
    assert_eq!((tries, s.count[1] as usize), (2, n));
    same("recovered", &out[..n], &vals);
}

#[test]
fn repeated_runs_are_identical() {
    let gpu = Gpu::new().unwrap();
    let keys: Vec<u32> = random(1 << 20, 29).iter().map(|v| v % 1000).collect();
    for _ in 0..20 { sort_case(&gpu, "repeat", &keys, 32); }
}

/// Holds the GPU for several seconds in one submission, so the desktop may stutter.
#[test]
#[ignore = "occupies the GPU for several seconds"]
fn long_submission_survives_the_watchdog() {
    let gpu = Gpu::new().unwrap();
    let b = gpu.upload(&vec![1; 256]).unwrap();
    let run = |passes: u32, iters: u32| {
        let mut r = gpu.recorder().unwrap();
        for _ in 0..passes { r.fixed("burn", 4096, args![&b, iters]).unwrap(); }
        let c = r.finish().unwrap();
        let t = Instant::now();
        c.run().map(|_| t.elapsed().as_secs_f64())
    };
    let mut iters = 1000;
    let mut t = run(1, iters).unwrap();
    while t < 0.03 { iters *= 2; t = run(1, iters).unwrap(); }
    println!("one pass: {:.1} ms", t * 1e3);
    for secs in [1.0, 3.0, 6.0] {
        let passes = (secs / t) as u32;
        let got = run(passes, iters).unwrap_or_else(|e| panic!("{secs} s submission of {passes} passes: {e}"));
        println!("{passes} passes in one submission: {got:.2} s, ok");
    }
    scan_case(&gpu, 1_000_003, false); // device must still work afterwards
}

/// Measures the sequential directive walk planned for the preprocessor.
#[test]
#[ignore = "a measurement, not a check"]
fn probe_sequential_walk() {
    let gpu = Gpu::new().unwrap();
    let (lines, names, spacing) = (100_000usize, 1u32 << 17, 40);
    let toks = lines * spacing + 8;
    let kind = gpu.upload_bytes(&vec![1u8; toks]).unwrap();
    let pos = gpu.upload(&(0..toks as u32).collect::<Vec<_>>()).unwrap();
    let val = gpu.upload(&random(toks, 5).iter().map(|v| v % names).collect::<Vec<_>>()).unwrap();
    let line = gpu.upload(&(0..lines).map(|i| (i * spacing) as u32).collect::<Vec<_>>()).unwrap();
    let (table, out) = (gpu.upload(&vec![0; names as usize]).unwrap(), gpu.alloc(1).unwrap());
    let st = StatusBlock::new(&gpu).unwrap();
    let mut r = gpu.recorder().unwrap();
    r.single("probe_walk", args![&st.buf, &kind, &pos, &val, &line, lines as u32, &table, &out]).unwrap();
    let c = r.finish().unwrap();
    let t = Instant::now();
    c.run().unwrap();
    println!("{lines} directive lines: {:.1} ms", t.elapsed().as_secs_f64() * 1e3);
}

/// The A770 has no fp64, so constants use soft floating point. Neighbouring
/// work-items take different branches on purpose: that has exposed compiler bugs.
#[test]
fn soft_float_matches_cpu() {
    let gpu = Gpu::new().unwrap();
    const N: usize = 1 << 20;
    let mut s = 88172645463325252u64;
    let mut next = || { s ^= s << 13; s ^= s >> 7; s ^= s << 17; s };
    let odd = [0u64, 1, 1 << 63, 0x7ff0 << 48, 0xfff0 << 48, 0x7ff8 << 48, (1 << 52) - 1, 1 << 52, (0x7ff0 << 48) - 1, 0x3ff0 << 48];
    let mut pick = || match next() % 8 {
        0 => odd[(next() % 10) as usize],
        1..4 => next(),
        _ => next() & 0x800f_ffff_ffff_ffff | (1023 - 60 + next() % 120) << 52,
    };
    let (x, y): (Vec<u64>, Vec<u64>) = (0..N).map(|_| (pick(), pick())).unzip();
    let ops: Vec<u32> = (0..N).map(|i| b"+-*/citf"[(i * 7 + i / 8) % 8] as u32).collect();
    let bytes = |v: &[u64]| v.iter().flat_map(|w| w.to_le_bytes()).collect::<Vec<u8>>();
    let (a, b, o, out) = (gpu.upload_bytes(&bytes(&x)).unwrap(), gpu.upload_bytes(&bytes(&y)).unwrap(), gpu.upload(&ops).unwrap(), gpu.alloc(2 * N).unwrap());
    let mut r = gpu.recorder().unwrap();
    r.fixed("fp_test", (N as u32).div_ceil(WG), args![&a, &b, &o, &out, N as u32]).unwrap();
    r.finish().unwrap().run().unwrap();
    let got = gpu.read_bytes(&out, 8 * N).unwrap();
    let (mut wrong, mut first) = (0, String::new());
    for i in 0..N {
        let g = u64::from_le_bytes(got[8 * i..][..8].try_into().unwrap());
        let (p, q) = (f64::from_bits(x[i]), f64::from_bits(y[i]));
        let real = |v: f64| if v.is_nan() { f64::from_bits(g).is_nan() } else { v.to_bits() == g };
        let ok = match ops[i] as u8 {
            b'+' => real(p + q), b'-' => real(p - q), b'*' => real(p * q), b'/' => real(p / q),
            b'c' => g as i64 == p.partial_cmp(&q).map_or(2, |o| o as i64),
            b'i' => real(x[i] as i64 as f64),
            b't' => p.is_nan() || p.abs() >= 9e18 || g == p as i64 as u64,
            _ => p.is_nan() || g == (p as f32).to_bits() as u64,
        };
        if !ok { wrong += 1; if first.is_empty() { first = format!("{:016x} {} {:016x} gave {g:016x}", x[i], ops[i] as u8 as char, y[i]); } }
    }
    assert_eq!(wrong, 0, "of {N}; first: {first}");
}
