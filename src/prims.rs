//! Data-parallel building blocks. Each reads its item count from a status slot,
//! so the GPU decides how much work every pass does.
use crate::{args, gpu::*};

const SCAN_BLOCK: usize = 4096;
const SORT_BLOCK: usize = 8192;

/// Scratch for one exclusive prefix sum over up to `cap` items.
pub struct Scan { l1: Buffer, l2: Buffer, sizes: Buffer }

impl Scan {
    pub fn new(gpu: &Gpu, cap: usize) -> Result<Self> {
        let n1 = cap.div_ceil(SCAN_BLOCK);
        Ok(Scan { l1: gpu.alloc(n1)?, l2: gpu.alloc(n1.div_ceil(SCAN_BLOCK))?, sizes: gpu.alloc(9)? })
    }

    pub fn size(&self, r: &mut Recorder, st: &StatusBlock, slot: u32, total: u32) -> Result<()> {
        let pass = r.passes();
        r.single("scan_size", args![&st.buf, pass, slot, total, &self.sizes])
    }

    /// `output` may be the same buffer as `input`. The sum goes to slot `total`.
    pub fn record(&self, r: &mut Recorder, st: &StatusBlock, slot: u32, total: u32, input: &Buffer, output: &Buffer) -> Result<()> {
        let s = &st.buf;
        r.sized("scan_reduce", &self.sizes, 0, args![input, &self.l1, s, slot, 0])?;
        r.sized("scan_reduce", &self.sizes, 1, args![&self.l1, &self.l2, s, slot, 1])?;
        r.sized("scan_top", &self.sizes, 2, args![&self.l2, s, slot, total])?;
        r.sized("scan_down", &self.sizes, 1, args![&self.l1, &self.l1, &self.l2, s, slot, 1])?;
        r.sized("scan_down", &self.sizes, 0, args![input, output, &self.l1, s, slot, 0])
    }
}

/// Keeps the values whose flag is 1, preserving order.
pub struct Compact { scan: Scan, index: Buffer, sizes: Buffer }

impl Compact {
    pub fn new(gpu: &Gpu, cap: usize) -> Result<Self> { Self::within(gpu, cap, gpu.alloc(cap)?) }

    /// `index` is scratch for `cap` items. Others may use it before and after.
    pub fn within(gpu: &Gpu, cap: usize, index: Buffer) -> Result<Self> {
        Ok(Compact { scan: Scan::new(gpu, cap)?, index, sizes: gpu.alloc(3)? })
    }

    /// Writes the kept count to `out_slot`; stops the pipeline if it exceeds that slot's capacity.
    pub fn record(&self, r: &mut Recorder, st: &StatusBlock, slot: u32, out_slot: u32, vals: &Buffer, flags: &Buffer, out: &Buffer) -> Result<()> {
        self.scan.size(r, st, slot, out_slot)?;
        self.scan.record(r, st, slot, out_slot, flags, &self.index)?;
        let pass = r.passes();
        r.single("size_pass", args![&st.buf, pass, slot, SCAN_BLOCK as u32, out_slot, &self.sizes, 0])?;
        r.sized("compact_scatter", &self.sizes, 0, args![vals, flags, &self.index, out, &st.buf, slot])
    }
}

/// Stable sort of u32 keys with u32 values. Uses `hist_slot` as a private counter.
pub struct Sort { scan: Scan, hist: Buffer, keys: Buffer, vals: Buffer, sizes: Buffer, hist_slot: u32 }

impl Sort {
    pub fn new(gpu: &Gpu, cap: usize, hist_slot: u32) -> Result<Self> { Self::within(gpu, cap, hist_slot, gpu.alloc(cap)?, gpu.alloc(cap)?) }

    /// `keys` and `vals` are scratch for `cap` items each. Others may use them before and after.
    pub fn within(gpu: &Gpu, cap: usize, hist_slot: u32, keys: Buffer, vals: Buffer) -> Result<Self> {
        let hist = Self::hist_len(cap);
        Ok(Sort { scan: Scan::new(gpu, hist)?, hist: gpu.alloc(hist)?, keys, vals, sizes: gpu.alloc(3)?, hist_slot })
    }

    /// Capacity that `hist_slot` must be given for `cap` items.
    pub fn hist_len(cap: usize) -> usize { cap.div_ceil(SORT_BLOCK) * 256 }

    /// Sorts in place by the low `bits` bits, which must be 16 or 32 so the
    /// result ends in the caller's buffers.
    pub fn record(&self, r: &mut Recorder, st: &StatusBlock, slot: u32, total: u32, keys: &Buffer, vals: &Buffer, bits: u32) -> Result<()> {
        assert!(bits == 16 || bits == 32);
        let s = &st.buf;
        let pass = r.passes();
        r.single("sort_size", args![s, pass, slot, self.hist_slot, &self.sizes])?;
        self.scan.size(r, st, self.hist_slot, total)?;
        let (mut a, mut b) = ((keys, vals), (&self.keys, &self.vals));
        for shift in (0..bits).step_by(8) {
            r.sized("sort_hist", &self.sizes, 0, args![a.0, &self.hist, s, slot, shift])?;
            self.scan.record(r, st, self.hist_slot, total, &self.hist, &self.hist)?;
            r.sized("sort_scatter", &self.sizes, 0, args![a.0, a.1, b.0, b.1, &self.hist, s, slot, shift])?;
            std::mem::swap(&mut a, &mut b);
        }
        Ok(())
    }
}
