use bitflags::bitflags;
use crc32fast::Hasher;

#[derive(Copy, Clone, Eq, PartialEq)]
pub enum AddrStep {
    Fixed,
    Increment,
    Decrement,
    Stride,
}

bitflags! {
    #[derive(Copy, Clone, Eq, PartialEq)]
    pub struct CtrlFlags: u16 {
        const ENABLE      = 0x0001;
        const CHAIN       = 0x0002;
        const CIRCULAR    = 0x0004;
        const IRQ_ON_DONE = 0x0008;
        const CRC_CHECK   = 0x0010;
        const SRC_PERIPH  = 0x0020;
        const DST_PERIPH  = 0x0040;
    }
}

pub const DESC_STATUS_IDLE: u32 = 0;
pub const DESC_STATUS_ACTIVE: u32 = 1;
pub const DESC_STATUS_DONE: u32 = 2;

#[derive(Copy, Clone)]
pub struct DmaDescriptor {
    pub src_addr: u32,
    pub dst_addr: u32,
    pub length: u32,
    pub burst_size: u16,
    pub src_step: AddrStep,
    pub dst_step: AddrStep,
    pub stride_row_bytes: u16,
    pub stride_jump: u16,
    pub next_idx: u16,
    pub flags: CtrlFlags,
    pub status: u32,
    pub crc_out: u32,
}

impl DmaDescriptor {
    pub const fn empty() -> Self {
        Self {
            src_addr: 0,
            dst_addr: 0,
            length: 0,
            burst_size: 1,
            src_step: AddrStep::Increment,
            dst_step: AddrStep::Increment,
            stride_row_bytes: 0,
            stride_jump: 0,
            next_idx: 0,
            flags: CtrlFlags::empty(),
            status: DESC_STATUS_IDLE,
            crc_out: 0,
        }
    }
}

#[derive(Clone)]
pub struct ChannelState {
    pub active: bool,
    pub cur_desc_idx: u16,
    pub cur_src: u32,
    pub cur_dst: u32,
    pub remaining: u32,
    pub row_progress: u16,
    pub burst_grants: u32,
    pub bytes_moved: u32,
    pub descs_completed: u32,
    pub max_descs: u32,
    pub irq_pending: bool,
    pub irq_count: u32,
    pub last_crc: u32,
    pub hasher: Hasher,
}

impl ChannelState {
    pub fn new() -> Self {
        Self {
            active: false,
            cur_desc_idx: 0,
            cur_src: 0,
            cur_dst: 0,
            remaining: 0,
            row_progress: 0,
            burst_grants: 0,
            bytes_moved: 0,
            descs_completed: 0,
            max_descs: 0,
            irq_pending: false,
            irq_count: 0,
            last_crc: 0,
            hasher: Hasher::new(),
        }
    }

    pub fn reset(&mut self) {
        self.active = false;
        self.cur_desc_idx = 0;
        self.cur_src = 0;
        self.cur_dst = 0;
        self.remaining = 0;
        self.row_progress = 0;
        self.burst_grants = 0;
        self.bytes_moved = 0;
        self.descs_completed = 0;
        self.max_descs = 0;
        self.irq_pending = false;
        self.irq_count = 0;
        self.last_crc = 0;
        self.hasher = Hasher::new();
    }
}
