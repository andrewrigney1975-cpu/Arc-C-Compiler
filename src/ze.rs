//! The small part of the Level Zero C API that arccc uses.
#![allow(clippy::too_many_arguments)]
use std::ffi::{c_char, c_void};

pub type Handle = *mut c_void;
pub type Ptr = *const c_void;

#[repr(C)]
pub struct ContextDesc { pub stype: u32, pub next: Ptr, pub flags: u32 }
#[repr(C)]
pub struct QueueDesc { pub stype: u32, pub next: Ptr, pub ordinal: u32, pub index: u32, pub flags: u32, pub mode: u32, pub priority: u32 }
#[repr(C)]
pub struct ListDesc { pub stype: u32, pub next: Ptr, pub ordinal: u32, pub flags: u32 }
#[repr(C)]
pub struct DeviceMemDesc { pub stype: u32, pub next: Ptr, pub flags: u32, pub ordinal: u32 }
#[repr(C)]
pub struct HostMemDesc { pub stype: u32, pub next: Ptr, pub flags: u32 }
#[repr(C)]
pub struct ModuleDesc { pub stype: u32, pub next: Ptr, pub format: u32, pub size: usize, pub data: *const u8, pub flags: *const c_char, pub constants: Ptr }
#[repr(C)]
pub struct KernelDesc { pub stype: u32, pub next: Ptr, pub flags: u32, pub name: *const c_char }
#[repr(C)]
pub struct GroupCount { pub x: u32, pub y: u32, pub z: u32 }

#[repr(C)]
pub struct EventPoolDesc { pub stype: u32, pub next: Ptr, pub flags: u32, pub count: u32 }
#[repr(C)]
pub struct EventDesc { pub stype: u32, pub next: Ptr, pub index: u32, pub signal: u32, pub wait: u32 }
/// Global start and end, then context start and end, in timer ticks.
#[repr(C)]
#[derive(Default, Clone, Copy)]
pub struct Timestamps { pub start: u64, pub end: u64, pub ctx_start: u64, pub ctx_end: u64 }

pub const EVENT_POOL_DESC: u32 = 0x10;
pub const EVENT_DESC: u32 = 0x11;
pub const CONTEXT_DESC: u32 = 0xd;
pub const QUEUE_DESC: u32 = 0xe;
pub const LIST_DESC: u32 = 0xf;
pub const DEVICE_MEM_DESC: u32 = 0x15;
pub const HOST_MEM_DESC: u32 = 0x16;
pub const MODULE_DESC: u32 = 0x1b;
pub const KERNEL_DESC: u32 = 0x1d;
pub const FORMAT_SPIRV: u32 = 0;
pub const FORMAT_NATIVE: u32 = 1;

// raw-dylib means no import library is needed to build.
#[link(name = "ze_loader", kind = "raw-dylib")]
extern "C" {
    pub fn zeInit(flags: u32) -> u32;
    pub fn zeDriverGet(count: *mut u32, drivers: *mut Handle) -> u32;
    pub fn zeDeviceGet(driver: Handle, count: *mut u32, devices: *mut Handle) -> u32;
    pub fn zeContextCreate(driver: Handle, desc: *const ContextDesc, out: *mut Handle) -> u32;
    pub fn zeContextDestroy(ctx: Handle) -> u32;
    pub fn zeCommandQueueCreate(ctx: Handle, dev: Handle, desc: *const QueueDesc, out: *mut Handle) -> u32;
    pub fn zeCommandQueueDestroy(q: Handle) -> u32;
    pub fn zeCommandQueueExecuteCommandLists(q: Handle, n: u32, lists: *mut Handle, fence: Handle) -> u32;
    pub fn zeCommandQueueSynchronize(q: Handle, timeout: u64) -> u32;
    pub fn zeCommandListCreate(ctx: Handle, dev: Handle, desc: *const ListDesc, out: *mut Handle) -> u32;
    pub fn zeCommandListDestroy(l: Handle) -> u32;
    pub fn zeCommandListClose(l: Handle) -> u32;
    pub fn zeCommandListAppendBarrier(l: Handle, signal: Handle, n: u32, waits: *mut Handle) -> u32;
    pub fn zeCommandListAppendMemoryCopy(l: Handle, dst: Handle, src: Ptr, size: usize, signal: Handle, n: u32, waits: *mut Handle) -> u32;
    pub fn zeCommandListAppendLaunchKernel(l: Handle, k: Handle, groups: *const GroupCount, signal: Handle, n: u32, waits: *mut Handle) -> u32;
    pub fn zeCommandListAppendLaunchKernelIndirect(l: Handle, k: Handle, groups: *const GroupCount, signal: Handle, n: u32, waits: *mut Handle) -> u32;
    pub fn zeEventPoolCreate(ctx: Handle, desc: *const EventPoolDesc, n: u32, devs: *mut Handle, out: *mut Handle) -> u32;
    pub fn zeEventPoolDestroy(pool: Handle) -> u32;
    pub fn zeEventCreate(pool: Handle, desc: *const EventDesc, out: *mut Handle) -> u32;
    pub fn zeEventDestroy(event: Handle) -> u32;
    pub fn zeEventQueryStatus(event: Handle) -> u32;
    pub fn zeEventQueryKernelTimestamp(event: Handle, out: *mut Timestamps) -> u32;
    pub fn zeMemAllocDevice(ctx: Handle, desc: *const DeviceMemDesc, size: usize, align: usize, dev: Handle, out: *mut Handle) -> u32;
    pub fn zeMemAllocHost(ctx: Handle, desc: *const HostMemDesc, size: usize, align: usize, out: *mut Handle) -> u32;
    pub fn zeMemFree(ctx: Handle, p: Handle) -> u32;
    pub fn zeModuleCreate(ctx: Handle, dev: Handle, desc: *const ModuleDesc, out: *mut Handle, log: *mut Handle) -> u32;
    pub fn zeModuleDestroy(m: Handle) -> u32;
    pub fn zeKernelCreate(m: Handle, desc: *const KernelDesc, out: *mut Handle) -> u32;
    pub fn zeKernelDestroy(k: Handle) -> u32;
    pub fn zeKernelSetGroupSize(k: Handle, x: u32, y: u32, z: u32) -> u32;
    pub fn zeKernelSetIndirectAccess(k: Handle, flags: u32) -> u32;
    pub fn zeKernelSetArgumentValue(k: Handle, index: u32, size: usize, value: Ptr) -> u32;
}
