//! Device setup, buffers, and the pass recorder.
use std::sync::{Mutex, MutexGuard, OnceLock};
use crate::ze::*;
use std::{cell::RefCell, collections::{BTreeMap, HashMap}, ffi::CString, fmt, ptr, rc::Rc};

mod modules {
    include!(concat!(env!("OUT_DIR"), "/modules.rs"));
}

#[derive(Debug, Clone, PartialEq)]
pub enum Error {
    /// A Level Zero call failed.
    Driver { call: &'static str, code: u32 },
    /// The pipeline stopped itself; see `Status`.
    Pipeline(Status),
    /// Something is wrong with the files or options.
    Input(String),
}
pub type Result<T> = std::result::Result<T, Error>;

impl fmt::Display for Error {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        match self {
            Error::Driver { call, code } => write!(f, "{call} failed with 0x{code:08x}"),
            Error::Pipeline(s) => write!(f, "pipeline stopped: {:?} in pass {}", s.state, s.pass),
            Error::Input(s) => f.write_str(s),
        }
    }
}
impl std::error::Error for Error {}

macro_rules! ze {
    ($f:ident($($a:expr),* $(,)?)) => {
        match unsafe { $f($($a),*) } {
            0 => Ok(()),
            code => Err(Error::Driver { call: stringify!($f), code }),
        }
    };
}

struct Device {
    dev: Handle,
    ctx: Handle,
    queue: Handle,
    modules: Vec<Handle>,
    kernels: RefCell<HashMap<&'static str, Handle>>,
    profiling: std::cell::Cell<bool>,
    /// Freed device memory by its size in words, for the next attempt. Allocating all tables takes several ms.
    spare: RefCell<BTreeMap<usize, Vec<Handle>>>,
}

/// Larger buffers (in words) go back to the driver, so that big compilations do not keep memory they no longer need.
const MOST_SPARE: usize = 1 << 20;

impl Drop for Device {
    fn drop(&mut self) {
        unsafe {
            for p in self.spare.get_mut().values().flatten() { zeMemFree(self.ctx, *p); }
            for k in self.kernels.get_mut().values() { zeKernelDestroy(*k); }
            for m in &self.modules { zeModuleDestroy(*m); }
            if !self.queue.is_null() { zeCommandQueueDestroy(self.queue); }
            zeContextDestroy(self.ctx);
        }
    }
}

/// Submissions let kernels follow pointers, so the driver walks every live
/// allocation of the process, including those of other `Gpu`s. Allocating or
/// freeing on another thread meanwhile lost the device, so these take turns.
static MEMORY: Mutex<()> = Mutex::new(());
fn memory_lock() -> MutexGuard<'static, ()> { MEMORY.lock().unwrap_or_else(|e| e.into_inner()) }

#[derive(Clone)]
pub struct Gpu(Rc<Device>);

/// Device memory holding `len` u32 elements, with room for `room`. Its contents are random at first.
/// One with no room is a part of another.
pub struct Buffer { ptr: Handle, len: usize, room: usize, dev: Rc<Device> }

impl Buffer {
    pub fn len(&self) -> usize { self.len }
    pub fn address(&self) -> u64 { self.ptr as u64 }
    pub fn is_empty(&self) -> bool { self.len == 0 }
    /// The same memory from element `from` on, which must not be used after `self` is dropped.
    pub fn part(&self, from: usize, len: usize) -> Buffer {
        assert!(from + len <= self.len);
        Buffer { ptr: unsafe { self.ptr.cast::<u32>().add(from).cast() }, len, room: 0, dev: self.dev.clone() }
    }
}
impl Drop for Buffer {
    fn drop(&mut self) {
        if self.room == 0 { return; }
        if self.room <= MOST_SPARE { self.dev.spare.borrow_mut().entry(self.room).or_default().push(self.ptr); return; }
        let _lock = memory_lock();
        unsafe { zeMemFree(self.dev.ctx, self.ptr); }
    }
}

struct Staging { ptr: Handle, dev: Rc<Device> }
impl Drop for Staging {
    fn drop(&mut self) { let _lock = memory_lock(); unsafe { zeMemFree(self.dev.ctx, self.ptr); } }
}

impl Gpu {
    pub fn new() -> Result<Gpu> {
        ze!(zeInit(0))?;
        let (mut n, mut driver, mut dev) = (1, ptr::null_mut(), ptr::null_mut());
        ze!(zeDriverGet(&mut n, &mut driver))?;
        n = 1;
        ze!(zeDeviceGet(driver, &mut n, &mut dev))?;
        let mut ctx = ptr::null_mut();
        ze!(zeContextCreate(driver, &ContextDesc { stype: CONTEXT_DESC, next: ptr::null(), flags: 0 }, &mut ctx))?;
        let mut d = Device { dev, ctx, queue: ptr::null_mut(), modules: vec![], kernels: Default::default(), profiling: Default::default(), spare: Default::default() };
        let desc = QueueDesc { stype: QUEUE_DESC, next: ptr::null(), ordinal: 0, index: 0, flags: 0, mode: 0, priority: 0 };
        ze!(zeCommandQueueCreate(ctx, dev, &desc, &mut d.queue))?;
        for (_, native, spirv) in modules::MODULES {
            let load = |format, code: &[u8]| {
                let desc = ModuleDesc { stype: MODULE_DESC, next: ptr::null(), format, size: code.len(), data: code.as_ptr(), flags: c"".as_ptr(), constants: ptr::null() };
                let mut m = ptr::null_mut();
                ze!(zeModuleCreate(ctx, dev, &desc, &mut m, ptr::null_mut())).map(|_| m)
            };
            d.modules.push(load(FORMAT_NATIVE, native).or_else(|_| load(FORMAT_SPIRV, spirv))?);
        }
        Ok(Gpu(Rc::new(d)))
    }

    /// Makes later recorders collect a timestamp for every pass.
    pub fn set_profiling(&self, on: bool) { self.0.profiling.set(on); }
    pub fn profiling(&self) -> bool { self.0.profiling.get() }

    fn kernel(&self, name: &'static str) -> Result<Handle> {
        if let Some(k) = self.0.kernels.borrow().get(name) { return Ok(*k); }
        let cname = CString::new(name).unwrap();
        let desc = KernelDesc { stype: KERNEL_DESC, next: ptr::null(), flags: 0, name: cname.as_ptr() };
        let mut last = Error::Driver { call: "zeKernelCreate", code: 0 };
        for m in &self.0.modules {
            let mut k = ptr::null_mut();
            match ze!(zeKernelCreate(*m, &desc, &mut k)) {
                Ok(()) => {
                    ze!(zeKernelSetIndirectAccess(k, 2))?; // kernels follow device pointers in `Ctx`
                    self.0.kernels.borrow_mut().insert(name, k);
                    return Ok(k);
                }
                Err(e) => last = e,
            }
        }
        Err(last)
    }

    pub fn alloc(&self, len: usize) -> Result<Buffer> {
        let room = len.max(1);
        if let Some((&room, list)) = self.0.spare.borrow_mut().range_mut(room..=2 * room + 1024).find(|x| !x.1.is_empty()) {
            return Ok(Buffer { ptr: list.pop().unwrap(), len, room, dev: self.0.clone() });
        }
        let desc = DeviceMemDesc { stype: DEVICE_MEM_DESC, next: ptr::null(), flags: 0, ordinal: 0 };
        let mut p = ptr::null_mut();
        let _lock = memory_lock();
        ze!(zeMemAllocDevice(self.0.ctx, &desc, room * 4, 64, self.0.dev, &mut p))?;
        Ok(Buffer { ptr: p, len, room, dev: self.0.clone() })
    }

    fn staging(&self, len: usize) -> Result<Staging> {
        let desc = HostMemDesc { stype: HOST_MEM_DESC, next: ptr::null(), flags: 0 };
        let mut p = ptr::null_mut();
        let _lock = memory_lock();
        ze!(zeMemAllocHost(self.0.ctx, &desc, len * 4, 64, &mut p))?;
        Ok(Staging { ptr: p, dev: self.0.clone() })
    }

    pub fn write(&self, dst: &Buffer, data: &[u32]) -> Result<()> {
        assert!(data.len() <= dst.len);
        if data.is_empty() { return Ok(()); }
        let s = self.staging(data.len())?;
        unsafe { ptr::copy_nonoverlapping(data.as_ptr(), s.ptr.cast(), data.len()) };
        let r = self.recorder()?;
        ze!(zeCommandListAppendMemoryCopy(r.list, dst.ptr, s.ptr, data.len() * 4, ptr::null_mut(), 0, ptr::null_mut()))?;
        r.finish()?.run()
    }

    pub fn read(&self, src: &Buffer, len: usize) -> Result<Vec<u32>> {
        assert!(len <= src.len);
        if len == 0 { return Ok(vec![]); }
        let s = self.staging(len)?;
        let r = self.recorder()?;
        ze!(zeCommandListAppendMemoryCopy(r.list, s.ptr, src.ptr, len * 4, ptr::null_mut(), 0, ptr::null_mut()))?;
        r.finish()?.run()?;
        Ok(unsafe { std::slice::from_raw_parts(s.ptr.cast::<u32>(), len) }.to_vec())
    }

    pub fn upload(&self, data: &[u32]) -> Result<Buffer> {
        let b = self.alloc(data.len())?;
        self.write(&b, data)?;
        Ok(b)
    }

    /// Byte buffers are padded to a whole number of u32s.
    pub fn alloc_bytes(&self, len: usize) -> Result<Buffer> { self.alloc(len.div_ceil(4)) }

    pub fn upload_bytes(&self, data: &[u8]) -> Result<Buffer> {
        let words: Vec<u32> = data
            .chunks(4)
            .map(|c| c.iter().rev().fold(0, |w, b| w << 8 | *b as u32))
            .collect();
        self.upload(&words)
    }

    pub fn read_bytes(&self, src: &Buffer, len: usize) -> Result<Vec<u8>> {
        let mut out: Vec<u8> = self.read(src, len.div_ceil(4))?.iter().flat_map(|w| w.to_le_bytes()).collect();
        out.truncate(len);
        Ok(out)
    }

    pub fn recorder(&self) -> Result<Recorder> {
        let desc = ListDesc { stype: LIST_DESC, next: ptr::null(), ordinal: 0, flags: 0 };
        let mut list = ptr::null_mut();
        ze!(zeCommandListCreate(self.0.ctx, self.0.dev, &desc, &mut list))?;
        Ok(Recorder { gpu: self.clone(), list, passes: 0, stopped: false, profile: if self.profiling() { Some(Profile::default()) } else { None } })
    }
}

pub enum Arg<'a> { Buf(&'a Buffer), U32(u32) }
impl<'a> From<&'a Buffer> for Arg<'a> { fn from(b: &'a Buffer) -> Self { Arg::Buf(b) } }
impl From<u32> for Arg<'_> { fn from(v: u32) -> Self { Arg::U32(v) } }

#[macro_export]
macro_rules! args { ($($a:expr),* $(,)?) => { &[$($crate::gpu::Arg::from($a)),*] }; }

/// Work-items per group for every data-parallel kernel (`WG` in common.h).
pub const WG: u32 = 256;

/// Records passes into one command list. Buffers used by a recorded pass must
/// outlive the resulting `Commands`.
pub struct Recorder { gpu: Gpu, list: Handle, passes: u32, stopped: bool, profile: Option<Profile> }

/// One timestamp event per pass.
#[derive(Default)]
struct Profile { pools: Vec<Handle>, events: Vec<(&'static str, Handle)> }
const POOL: usize = 256;

impl Drop for Profile {
    fn drop(&mut self) {
        unsafe {
            for (_, e) in &self.events { zeEventDestroy(*e); }
            for p in &self.pools { zeEventPoolDestroy(*p); }
        }
    }
}

/// For debugging: ARCCC_DUMP=pass=file stops before the first use of `pass` and
/// saves every table, so tools/models/replay.c can run that pass on the CPU.
pub fn dump_request() -> Option<(&'static str, &'static str)> {
    static REQUEST: OnceLock<Option<String>> = OnceLock::new();
    REQUEST.get_or_init(|| std::env::var("ARCCC_DUMP").ok()).as_deref()?.split_once('=')
}

impl Recorder {
    pub fn passes(&self) -> u32 { self.passes }
    /// Did a `dump_request` stop the recording?
    pub fn stopped(&self) -> bool { self.stopped }

    fn bind(&mut self, name: &'static str, group: u32, args: &[Arg]) -> Result<Handle> {
        let k = self.gpu.kernel(name)?;
        ze!(zeKernelSetGroupSize(k, group, 1, 1))?;
        for (i, a) in args.iter().enumerate() {
            match a {
                Arg::Buf(b) => ze!(zeKernelSetArgumentValue(k, i as u32, 8, (&raw const b.ptr).cast()))?,
                Arg::U32(v) => ze!(zeKernelSetArgumentValue(k, i as u32, 4, (&raw const *v).cast()))?,
            }
        }
        self.passes += 1;
        Ok(k)
    }

    /// The event a pass should signal, or null when not profiling.
    fn event(&mut self, name: &'static str) -> Result<Handle> {
        let Some(p) = &mut self.profile else { return Ok(ptr::null_mut()) };
        let index = p.events.len() % POOL;
        if index == 0 {
            let desc = EventPoolDesc { stype: EVENT_POOL_DESC, next: ptr::null(), flags: 1 | 4, count: POOL as u32 };
            let mut pool = ptr::null_mut();
            ze!(zeEventPoolCreate(self.gpu.0.ctx, &desc, 0, ptr::null_mut(), &mut pool))?;
            p.pools.push(pool);
        }
        let desc = EventDesc { stype: EVENT_DESC, next: ptr::null(), index: index as u32, signal: 0, wait: 0 };
        let mut e = ptr::null_mut();
        ze!(zeEventCreate(*p.pools.last().unwrap(), &desc, &mut e))?;
        p.events.push((name, e));
        Ok(e)
    }

    fn barrier(&self) -> Result<()> {
        ze!(zeCommandListAppendBarrier(self.list, ptr::null_mut(), 0, ptr::null_mut()))
    }

    fn skip(&mut self, name: &str) -> bool {
        self.stopped |= dump_request().is_some_and(|(pass, _)| pass == name);
        self.stopped
    }

    /// Runs a kernel as a single work-item.
    pub fn single(&mut self, name: &'static str, args: &[Arg]) -> Result<()> {
        if self.skip(name) { return Ok(()); }
        let (k, e) = (self.bind(name, 1, args)?, self.event(name)?);
        let one = GroupCount { x: 1, y: 1, z: 1 };
        ze!(zeCommandListAppendLaunchKernel(self.list, k, &one, e, 0, ptr::null_mut()))?;
        self.barrier()
    }

    /// Runs a kernel over a group count fixed at record time.
    pub fn fixed(&mut self, name: &'static str, groups: u32, args: &[Arg]) -> Result<()> {
        if self.skip(name) { return Ok(()); }
        let (k, e) = (self.bind(name, WG, args)?, self.event(name)?);
        let n = GroupCount { x: groups, y: 1, z: 1 };
        ze!(zeCommandListAppendLaunchKernel(self.list, k, &n, e, 0, ptr::null_mut()))?;
        self.barrier()
    }

    /// Runs a kernel over the group count the GPU wrote to entry `index` of `sizes`.
    pub fn sized(&mut self, name: &'static str, sizes: &Buffer, index: usize, args: &[Arg]) -> Result<()> {
        if self.skip(name) { return Ok(()); }
        assert!((index + 1) * 3 <= sizes.len);
        let (k, e) = (self.bind(name, WG, args)?, self.event(name)?);
        let at = unsafe { sizes.ptr.cast::<GroupCount>().add(index) };
        ze!(zeCommandListAppendLaunchKernelIndirect(self.list, k, at, e, 0, ptr::null_mut()))?;
        self.barrier()
    }

    pub fn finish(self) -> Result<Commands> {
        ze!(zeCommandListClose(self.list))?;
        Ok(Commands(self))
    }
}
impl Drop for Recorder {
    fn drop(&mut self) { unsafe { zeCommandListDestroy(self.list); } }
}

/// The largest program takes less than a second.
const PATIENCE_NS: u64 = 15_000_000_000;
const NOT_READY: u32 = 1;

/// A finished command list, which can be submitted repeatedly.
pub struct Commands(Recorder);
impl Commands {
    pub fn run(&self) -> Result<()> {
        let q = self.0.gpu.0.queue;
        let mut list = self.0.list;
        let _lock = memory_lock();
        ze!(zeCommandQueueExecuteCommandLists(q, 1, &mut list, ptr::null_mut()))?;
        // Windows resets the GPU for some faults, but not for a kernel that merely loops. Nothing can
        // stop that one, and ending the process meanwhile has frozen the computer, so only warn.
        if unsafe { zeCommandQueueSynchronize(q, PATIENCE_NS) } == NOT_READY {
            let text = format!("arccc: the GPU has been busy for {} s. A kernel may be in an endless loop.\n\
                Do NOT stop process {}: that can freeze the computer. Save your work and restart Windows.\n", PATIENCE_NS / 1_000_000_000, std::process::id());
            let _ = std::io::Write::write_all(&mut std::io::stderr(), text.as_bytes());
            self.print_stuck();
        }
        ze!(zeCommandQueueSynchronize(q, u64::MAX)).inspect_err(|_| self.print_stuck())
    }

    /// Names the first pass that never finished. Passes run strictly in order, so
    /// one failed run is enough. Never bisect by rerunning: many GPU resets in a
    /// row can take down the whole machine.
    fn print_stuck(&self) {
        let Some(p) = &self.0.profile else { return };
        match p.events.iter().position(|(_, e)| unsafe { zeEventQueryStatus(*e) } != 0) {
            Some(i) => eprintln!("pass {} of {} did not finish: {}", i + 1, p.events.len(), p.events[i].0),
            None => eprintln!("all {} passes finished", p.events.len()),
        }
    }

    /// Prints GPU time per kernel, slowest first.
    pub fn print_profile(&self) -> Result<()> {
        const TICK_MS: f64 = 52.0833e-6; // reported by the A770
        let Some(p) = &self.0.profile else { return Ok(()) };
        let mut by_name: HashMap<&str, (u32, f64)> = HashMap::new();
        let (mut first, mut last) = (u64::MAX, 0);
        for (name, e) in &p.events {
            let mut t = Timestamps::default();
            ze!(zeEventQueryKernelTimestamp(*e, &mut t))?;
            (first, last) = (first.min(t.start), last.max(t.end));
            let row = by_name.entry(name).or_default();
            row.0 += 1;
            row.1 += t.end.saturating_sub(t.start) as f64 * TICK_MS;
        }
        let mut rows: Vec<_> = by_name.into_iter().collect();
        rows.sort_by(|a, b| b.1 .1.total_cmp(&a.1 .1));
        eprintln!("GPU time {:.2} ms in {} passes", last.saturating_sub(first) as f64 * TICK_MS, p.events.len());
        for (name, (n, ms)) in rows.iter().take(25) { eprintln!("{ms:>9.3} ms {n:>4} x {name}"); }
        Ok(())
    }
}

// ---- Status block (layout shared with kernels/common.h) --------------------

pub const SLOTS: usize = 64;
const COUNT: usize = 16;
const NEED: usize = COUNT + SLOTS;
const CAP: usize = NEED + SLOTS;
const WORDS: usize = CAP + SLOTS;

#[derive(Debug, Clone, Copy, PartialEq)]
pub enum State { Ok, SourceError, NeedMemory, NeedRounds, InternalError, NeedFiles }

#[derive(Debug, Clone, PartialEq)]
pub struct Status { pub state: State, pub pass: u32, pub count: Vec<u32>, pub need: Vec<u32> }

/// GPU-side counts, capacities, and the pipeline's error state.
pub struct StatusBlock { pub buf: Buffer }

impl StatusBlock {
    pub fn new(gpu: &Gpu) -> Result<Self> { Ok(StatusBlock { buf: gpu.alloc(WORDS)? }) }

    /// Clears the state and sets (slot, count, capacity) for each entry.
    pub fn reset(&self, gpu: &Gpu, slots: &[(u32, u32, u32)]) -> Result<()> {
        let mut w = vec![0u32; WORDS];
        for &(slot, count, cap) in slots {
            w[COUNT + slot as usize] = count;
            w[CAP + slot as usize] = cap;
        }
        gpu.write(&self.buf, &w)
    }

    pub fn read(&self, gpu: &Gpu) -> Result<Status> {
        let w = gpu.read(&self.buf, WORDS)?;
        let state = match w[0] {
            0 => State::Ok,
            1 => State::SourceError,
            2 => State::NeedMemory,
            3 => State::NeedRounds,
            5 => State::NeedFiles,
            _ => State::InternalError,
        };
        Ok(Status { state, pass: w[1], count: w[COUNT..NEED].to_vec(), need: w[NEED..CAP].to_vec() })
    }
}

/// Runs `attempt` until it stops asking for memory. `caps[slot]` is grown from
/// the GPU's own numbers, so the host needs no knowledge of what a slot holds.
/// Set ARCCC_GROW to see which slots (numbered as in tables.txt) cause retries.
pub fn run_growing<T>(caps: &mut [u32; SLOTS], mut attempt: impl FnMut(&[u32; SLOTS]) -> Result<(Status, T)>) -> Result<(Status, T)> {
    loop {
        let (st, out) = attempt(caps)?;
        match st.state {
            State::Ok | State::NeedFiles => return Ok((st, out)),
            State::NeedMemory => {
                let mut grew = false;
                for (i, (c, n)) in caps.iter_mut().zip(&st.need).enumerate() {
                    if n > c { if std::env::var_os("ARCCC_GROW").is_some() { eprintln!("grow slot {i}: {c} -> {n}"); } *c = *n; grew = true; }
                }
                if !grew { return Err(Error::Pipeline(st)); }
            }
            _ => return Err(Error::Pipeline(st)),
        }
    }
}
