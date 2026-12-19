use bitflags::bitflags;

pub const MEM_SIZE: usize = 256 * 1024;
pub const DASD_SIZE: usize = 64 * 1024;

bitflags! {
    #[derive(Clone, Copy, Debug, PartialEq, Eq)]
    pub struct CcwFlags: u8 {
        const CD  = 0x80; // Chain Data
        const CC  = 0x40; // Chain Command
        const SLI = 0x20; // Suppress Length Indication
        const SKIP = 0x10; // Skip data transfer
        const PCI = 0x08; // Program Controlled Interruption
    }
}

#[derive(Clone, Copy, Debug)]
pub struct Psw {
    pub cc: u8,         // 2-bit Condition Code (0..3)
    pub prog_mask: u8,  // 4-bit program mask
    pub ilc: u8,        // 2-bit instruction length code (1,2,3 halfwords)
    pub problem_state: bool,
    pub ic: u32,        // 24-bit Instruction Counter (byte address)
}

impl Psw {
    pub fn new(entry: u32) -> Self {
        Self {
            cc: 0,
            prog_mask: 0x0F,
            ilc: 0,
            problem_state: false,
            ic: entry & 0x00FF_FFFF,
        }
    }

    pub fn pack(&self) -> u64 {
        let mut w: u64 = 0;
        if self.problem_state {
            w |= 1 << 48;
        }
        w |= ((self.ilc as u64) & 3) << 30;
        w |= ((self.cc as u64) & 3) << 28;
        w |= ((self.prog_mask as u64) & 0xF) << 24;
        w |= (self.ic as u64) & 0x00FF_FFFF;
        w
    }
}

pub struct CpuS360 {
    pub gpr: [u32; 16],
    pub fpr: [f64; 4], // F0, F2, F4, F6
    pub psw: Psw,
    pub mem: [u8; MEM_SIZE],
    pub dasd: [u8; DASD_SIZE],
    pub dasd_pos: usize,
    pub halted: bool,

    // Architectural & telemetry counters
    pub insn_count: u64,
    pub rx_count: u64,
    pub rs_count: u64,
    pub ss_count: u64,
    pub decimal_ops: u64,
    pub trt_ops: u64,
    pub ccw_io_ops: u64,
    pub svc_count: u64,
    pub simd_ops: u64,
}

impl CpuS360 {
    pub fn new(entry: u32) -> Self {
        Self {
            gpr: [0; 16],
            fpr: [0.0; 4],
            psw: Psw::new(entry),
            mem: [0; MEM_SIZE],
            dasd: [0; DASD_SIZE],
            dasd_pos: 0,
            halted: false,
            insn_count: 0,
            rx_count: 0,
            rs_count: 0,
            ss_count: 0,
            decimal_ops: 0,
            trt_ops: 0,
            ccw_io_ops: 0,
            svc_count: 0,
            simd_ops: 0,
        }
    }

    #[inline]
    pub fn eff_addr(&self, base: u8, index: u8, disp: u16) -> u32 {
        let b = if base == 0 { 0 } else { self.gpr[base as usize & 15] };
        let x = if index == 0 { 0 } else { self.gpr[index as usize & 15] };
        b.wrapping_add(x).wrapping_add(disp as u32) & ((MEM_SIZE as u32) - 1)
    }

    #[inline]
    pub fn read_u8(&self, addr: u32) -> u8 {
        self.mem[(addr as usize) & (MEM_SIZE - 1)]
    }

    #[inline]
    pub fn write_u8(&mut self, addr: u32, v: u8) {
        self.mem[(addr as usize) & (MEM_SIZE - 1)] = v;
    }

    #[inline]
    pub fn read_u16(&self, addr: u32) -> u16 {
        let a = (addr as usize) & (MEM_SIZE - 1);
        let b0 = self.mem[a];
        let b1 = self.mem[(a + 1) & (MEM_SIZE - 1)];
        u16::from_be_bytes([b0, b1])
    }

    #[inline]
    pub fn write_u16(&mut self, addr: u32, v: u16) {
        let bytes = v.to_be_bytes();
        let a = (addr as usize) & (MEM_SIZE - 1);
        self.mem[a] = bytes[0];
        self.mem[(a + 1) & (MEM_SIZE - 1)] = bytes[1];
    }

    #[inline]
    pub fn read_u32(&self, addr: u32) -> u32 {
        let a = (addr as usize) & (MEM_SIZE - 1);
        u32::from_be_bytes([
            self.mem[a],
            self.mem[(a + 1) & (MEM_SIZE - 1)],
            self.mem[(a + 2) & (MEM_SIZE - 1)],
            self.mem[(a + 3) & (MEM_SIZE - 1)],
        ])
    }

    #[inline]
    pub fn write_u32(&mut self, addr: u32, v: u32) {
        let bytes = v.to_be_bytes();
        let a = (addr as usize) & (MEM_SIZE - 1);
        self.mem[a] = bytes[0];
        self.mem[(a + 1) & (MEM_SIZE - 1)] = bytes[1];
        self.mem[(a + 2) & (MEM_SIZE - 1)] = bytes[2];
        self.mem[(a + 3) & (MEM_SIZE - 1)] = bytes[3];
    }

    #[inline]
    pub fn set_arith_cc(&mut self, val: i32) {
        self.psw.cc = if val == 0 {
            0
        } else if val < 0 {
            1
        } else {
            2
        };
    }

    #[inline]
    pub fn set_cmp_cc_signed(&mut self, a: i32, b: i32) {
        self.psw.cc = if a == b {
            0
        } else if a < b {
            1
        } else {
            2
        };
    }

    #[inline]
    pub fn set_cmp_cc_unsigned(&mut self, a: u32, b: u32) {
        self.psw.cc = if a == b {
            0
        } else if a < b {
            1
        } else {
            2
        };
    }
}
