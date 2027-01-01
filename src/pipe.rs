//! Builds a pipeline from named tables and passes.
//!
//! Kernel arguments are written as a space-separated list of table names and
//! integers, in kernel parameter order. `st` is the status block.
use crate::{gpu::*, prims::*};
use std::collections::HashMap;

const MAX_SIZES: usize = 1024;

pub struct Pipe {
    pub gpu: Gpu,
    st: StatusBlock,
    rec: Recorder,
    tables: HashMap<&'static str, Buffer>,
    caps: [u32; SLOTS],
    /// Tables in `Ctx` order, for `dump`.
    order: Vec<&'static str>,
    /// What `dump` left out, for tools/models/compile.c.
    left: String,
    sizes: Buffer,
    used: usize,
    /// Slots whose group count is already in `sizes`.
    sized: HashMap<u32, usize>,
    // Scratch buffers must live until the command list has run.
    scans: Vec<Scan>,
    compacts: Vec<Compact>,
    sorts: Vec<Sort>,
}

fn arg_list<'a>(st: &'a StatusBlock, tables: &'a HashMap<&'static str, Buffer>, list: &str) -> Vec<Arg<'a>> {
    list.split_whitespace()
        .map(|a| match a.parse::<u32>() {
            Ok(v) => Arg::U32(v),
            _ if a == "st" => Arg::Buf(&st.buf),
            _ => Arg::Buf(tables.get(a).unwrap_or_else(|| panic!("no table named {a}"))),
        })
        .collect()
}

impl Pipe {
    /// `counts` gives the item counts known before the pipeline starts.
    pub fn new(gpu: &Gpu, caps: &[u32; SLOTS], counts: &[(u32, usize)]) -> Result<Self> {
        let st = StatusBlock::new(gpu)?;
        let mut slots: Vec<_> = (0..SLOTS as u32).map(|s| (s, 0, caps[s as usize])).collect();
        for &(slot, n) in counts { slots[slot as usize].1 = n as u32; }
        st.reset(gpu, &slots)?;
        Ok(Pipe {
            gpu: gpu.clone(), st, rec: gpu.recorder()?, tables: HashMap::new(), caps: *caps, order: vec![], left: String::new(),
            sizes: gpu.alloc(3 * MAX_SIZES)?, used: 0, sized: HashMap::new(), scans: vec![], compacts: vec![], sorts: vec![],
        })
    }

    pub fn cap(&self, slot: u32) -> usize { self.caps[slot as usize] as usize }
    pub fn has(&self, name: &str) -> bool { self.tables.contains_key(name) }
    pub fn get(&self, name: &str) -> &Buffer {
        self.tables.get(name).unwrap_or_else(|| panic!("no table named {name}"))
    }
    pub fn add(&mut self, name: &'static str, buffer: Buffer) {
        assert!(self.tables.insert(name, buffer).is_none(), "table {name} exists");
    }
    /// Allocates every table in `kernels/tables.txt` that was not added already,
    /// then builds the pointer struct passed to kernels as `ctx`.
    pub fn allocate(&mut self, list: &'static [(&'static str, u32, usize)]) -> Result<()> {
        let mut ptrs = vec![self.st.buf.address()];
        for &(name, slot, width) in list {
            if !self.tables.contains_key(name) {
                let b = self.gpu.alloc_bytes(self.cap(slot) * width)?;
                self.add(name, b);
            }
            ptrs.push(self.tables[name].address());
            self.order.push(name);
        }
        let words: Vec<u32> = ptrs.iter().flat_map(|p| [*p as u32, (*p >> 32) as u32]).collect();
        let ctx = self.gpu.upload(&words)?;
        self.add("ctx", ctx);
        Ok(())
    }

    /// Lists a step for the CPU if recording has stopped.
    fn note(&mut self, step: std::fmt::Arguments) { if self.rec.stopped() { self.left += &format!("{step}\n"); } }

    /// `run` for kernels written with the PASS macro.
    pub fn pass(&mut self, slot: u32, kernel: &'static str, arg: u32) -> Result<()> {
        self.run(slot, kernel, &format!("ctx {arg}"))
    }

    /// Like `run`, but with one work-item per 2^shift items.
    pub fn run_scaled(&mut self, slot: u32, shift: u32, kernel: &'static str, args: &str) -> Result<()> {
        let (i, pass) = (self.next_size(), self.rec.passes());
        self.rec.single("size_pass", crate::args![&self.st.buf, pass, slot, WG << shift, slot, &self.sizes, i as u32])?;
        self.launch(i, kernel, args)?;
        self.note(format_args!("run {slot} {shift} {kernel} {args}"));
        Ok(())
    }

    /// Runs a kernel as one work-item. The kernel must check the state itself.
    pub fn one(&mut self, kernel: &'static str, args: &str) -> Result<()> {
        let a = arg_list(&self.st, &self.tables, args);
        self.rec.single(kernel, &a)?;
        self.note(format_args!("one 0 0 {kernel} {args}"));
        Ok(())
    }

    /// Declares that a pass changed the item count of `slot`.
    pub fn resized(&mut self, slot: u32) { self.sized.remove(&slot); }
    /// Makes every later pass look at the pipeline state again.
    pub fn recheck(&mut self) { self.sized.clear(); }

    fn next_size(&mut self) -> usize {
        self.used += 1;
        assert!(self.used <= MAX_SIZES, "raise MAX_SIZES");
        self.used - 1
    }

    /// Runs a kernel with one work-item per item of `slot`. If the slot does not
    /// fit its tables, this and all later passes do nothing.
    pub fn run(&mut self, slot: u32, kernel: &'static str, args: &str) -> Result<()> {
        let i = self.size(slot)?;
        self.launch(i, kernel, args)?;
        self.note(format_args!("run {slot} 0 {kernel} {args}"));
        Ok(())
    }

    /// Computes the group count for `slot`, unless it is still known.
    fn size(&mut self, slot: u32) -> Result<usize> {
        if let Some(&i) = self.sized.get(&slot) { return Ok(i); }
        let (i, pass) = (self.next_size(), self.rec.passes());
        self.rec.single("size_pass", crate::args![&self.st.buf, pass, slot, WG, slot, &self.sizes, i as u32])?;
        self.sized.insert(slot, i);
        Ok(i)
    }

    fn launch(&mut self, size: usize, kernel: &'static str, args: &str) -> Result<()> {
        let a = arg_list(&self.st, &self.tables, args);
        self.rec.sized(kernel, &self.sizes, size, &a)
    }

    /// Runs `kernel` over a group count computed by `sizer(st, sizes, index)`.
    pub fn run_custom(&mut self, sizer: &'static str, kernel: &'static str, args: &str) -> Result<()> {
        let i = self.next_size();
        self.rec.single(sizer, crate::args![&self.st.buf, &self.sizes, i as u32])?;
        self.launch(i, kernel, args)?;
        self.note(format_args!("custom 0 0 {kernel} {args}"));
        Ok(())
    }

    /// Exclusive prefix sum; the total becomes the count of slot `total`.
    pub fn scan(&mut self, slot: u32, total: u32, input: &str, output: &str) -> Result<()> {
        let scan = Scan::new(&self.gpu, self.cap(slot))?;
        scan.size(&mut self.rec, &self.st, slot, total)?;
        scan.record(&mut self.rec, &self.st, slot, total, &self.tables[input], &self.tables[output])?;
        self.scans.push(scan);
        self.note(format_args!("scan {slot} {total} {input} {output}"));
        self.resized(total);
        Ok(())
    }

    /// Lists the indices of items whose flag is 1. `iota` must hold 0, 1, 2...
    pub fn compact(&mut self, slot: u32, out_slot: u32, vals: &str, flags: &str, out: &str) -> Result<()> {
        let c = Compact::new(&self.gpu, self.cap(slot))?;
        c.record(&mut self.rec, &self.st, slot, out_slot, &self.tables[vals], &self.tables[flags], &self.tables[out])?;
        self.compacts.push(c);
        self.note(format_args!("compact {slot} {out_slot} {vals} {flags} {out}"));
        // If the list overflowed, no later pass may run: its rows are incomplete.
        self.recheck();
        self.size(out_slot)?;
        Ok(())
    }

    /// Stable in-place sort by the low `bits` (16 or 32) of `keys`.
    /// `hist_slot` and `total` are scratch; give `hist_slot` `Sort::hist_len` capacity.
    pub fn sort(&mut self, slot: u32, hist_slot: u32, total: u32, keys: &str, vals: &str, bits: u32) -> Result<()> {
        let s = Sort::new(&self.gpu, self.cap(slot), hist_slot)?;
        s.record(&mut self.rec, &self.st, slot, total, &self.tables[keys], &self.tables[vals], bits)?;
        self.sorts.push(s);
        self.note(format_args!("sort {slot} {bits} {keys} {vals}"));
        self.resized(hist_slot);
        self.resized(total);
        Ok(())
    }

    /// Submits everything and returns the final status with the tables.
    pub fn finish(self) -> Result<(Status, Done)> {
        let Pipe { gpu, st, rec, tables, order, left, scans, compacts, sorts, sizes, .. } = self;
        let cmds = rec.finish()?;
        cmds.run()?;
        drop((scans, compacts, sorts, sizes)); // not before the run
        if gpu.profiling() { cmds.print_profile()?; }
        if let Some((_, file)) = dump_request() {
            let mut out = vec![];
            for b in std::iter::once(&st.buf).chain(order.iter().map(|n| &tables[n])) {
                out.extend((b.len() as u64 * 4).to_le_bytes());
                out.extend(gpu.read_bytes(b, b.len() * 4)?);
            }
            std::fs::write(file, out).unwrap_or_else(|e| panic!("{file}: {e}"));
            std::fs::write(format!("{file}.passes"), left).unwrap_or_else(|e| panic!("{file}.passes: {e}"));
        }
        Ok((st.read(&gpu)?, Done { gpu, tables }))
    }
}

/// Tables of a pipeline that has run.
pub struct Done { gpu: Gpu, tables: HashMap<&'static str, Buffer> }

impl Done {
    pub fn bytes(&self, name: &str, len: usize) -> Result<Vec<u8>> { self.gpu.read_bytes(&self.tables[name], len) }
    pub fn words(&self, name: &str, len: usize) -> Result<Vec<u32>> { self.gpu.read(&self.tables[name], len) }
}
