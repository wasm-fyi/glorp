pub const IRAM_BASE: u32 = 0x4000_0000;
pub const DRAM_BASE: u32 = 0x3FFE_0000;
pub const MEM_SIZE: usize = 128 * 1024; // 64KB DRAM + 64KB IRAM/literal pool

pub struct XtensaLx6 {
    pub ar: [u32; 64],
    pub window_base: u32,
    pub window_start: u32,
    pub pc: u32,
    pub sar: u32,
    pub lbeg: u32,
    pub lend: u32,
    pub lcount: u32,
    pub ps: u32, // [17:16]=CALLINC, [18]=WOE, [11:8]=OWB
    pub halted: bool,

    // Memory: [0..64KB) = DRAM (0x3FFE_0000), [64KB..128KB) = IRAM (0x4000_0000)
    pub mem: Vec<u8>,

    // Telemetry
    pub insns: u64,
    pub narrow_insns: u64,
    pub loop_iters: u64,
    pub window_spills: u64,
    pub window_fills: u64,
    pub calls: u64,
}

impl XtensaLx6 {
    pub fn new() -> Self {
        Self {
            ar: [0; 64],
            window_base: 0,
            window_start: 1,
            pc: IRAM_BASE,
            sar: 0,
            lbeg: 0,
            lend: 0,
            lcount: 0,
            ps: 1 << 18, // WOE=1
            halted: false,
            mem: vec![0u8; MEM_SIZE],
            insns: 0,
            narrow_insns: 0,
            loop_iters: 0,
            window_spills: 0,
            window_fills: 0,
            calls: 0,
        }
    }

    pub fn reset(&mut self) {
        self.ar.fill(0);
        self.window_base = 0;
        self.window_start = 1;
        self.pc = IRAM_BASE;
        self.sar = 0;
        self.lbeg = 0;
        self.lend = 0;
        self.lcount = 0;
        self.ps = 1 << 18;
        self.halted = false;
        self.mem.fill(0);
        self.insns = 0;
        self.narrow_insns = 0;
        self.loop_iters = 0;
        self.window_spills = 0;
        self.window_fills = 0;
        self.calls = 0;
        // Initialize SP (a1) near top of DRAM
        self.set_ar(1, DRAM_BASE + 0xF000);
    }

    #[inline(always)]
    pub fn phys_reg(&self, wb: u32, r: u32) -> usize {
        (((wb * 4) + (r & 15)) & 63) as usize
    }

    #[inline(always)]
    pub fn get_ar(&self, r: u32) -> u32 {
        self.ar[self.phys_reg(self.window_base, r)]
    }

    #[inline(always)]
    pub fn set_ar(&mut self, r: u32, v: u32) {
        let idx = self.phys_reg(self.window_base, r);
        self.ar[idx] = v;
    }

    #[inline(always)]
    pub fn get_ar_at(&self, wb: u32, r: u32) -> u32 {
        self.ar[self.phys_reg(wb & 15, r)]
    }

    #[inline(always)]
    pub fn set_ar_at(&mut self, wb: u32, r: u32, v: u32) {
        let idx = self.phys_reg(wb & 15, r);
        self.ar[idx] = v;
    }

    #[inline(always)]
    pub fn callinc(&self) -> u32 {
        (self.ps >> 16) & 3
    }

    #[inline(always)]
    pub fn set_callinc(&mut self, inc: u32) {
        self.ps = (self.ps & !(3 << 16)) | ((inc & 3) << 16);
    }

    #[inline(always)]
    fn map_addr(&self, addr: u32) -> Option<usize> {
        if addr >= DRAM_BASE && addr < DRAM_BASE + 0x10000 {
            Some((addr - DRAM_BASE) as usize)
        } else if addr >= IRAM_BASE && addr < IRAM_BASE + 0x10000 {
            Some(0x10000 + (addr - IRAM_BASE) as usize)
        } else {
            None
        }
    }

    #[inline(always)]
    pub fn read8(&self, addr: u32) -> u8 {
        if let Some(off) = self.map_addr(addr) {
            self.mem[off]
        } else {
            0
        }
    }

    #[inline(always)]
    pub fn write8(&mut self, addr: u32, v: u8) {
        if let Some(off) = self.map_addr(addr) {
            self.mem[off] = v;
        }
    }

    #[inline(always)]
    pub fn read16(&self, addr: u32) -> u16 {
        let b0 = self.read8(addr) as u16;
        let b1 = self.read8(addr.wrapping_add(1)) as u16;
        b0 | (b1 << 8)
    }

    #[inline(always)]
    pub fn write16(&mut self, addr: u32, v: u16) {
        self.write8(addr, (v & 0xFF) as u8);
        self.write8(addr.wrapping_add(1), (v >> 8) as u8);
    }

    #[inline(always)]
    pub fn read32(&self, addr: u32) -> u32 {
        let a = addr & !3;
        let b0 = self.read8(a) as u32;
        let b1 = self.read8(a.wrapping_add(1)) as u32;
        let b2 = self.read8(a.wrapping_add(2)) as u32;
        let b3 = self.read8(a.wrapping_add(3)) as u32;
        b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
    }

    #[inline(always)]
    pub fn write32(&mut self, addr: u32, v: u32) {
        let a = addr & !3;
        self.write8(a, (v & 0xFF) as u8);
        self.write8(a.wrapping_add(1), ((v >> 8) & 0xFF) as u8);
        self.write8(a.wrapping_add(2), ((v >> 16) & 0xFF) as u8);
        self.write8(a.wrapping_add(3), ((v >> 24) & 0xFF) as u8);
    }

    // Authentic Xtensa WindowOverflow check & spill on ENTRY
    pub fn spill_windows_for_entry(&mut self, new_wb: u32) {
        // Check window_start bits for slots +1..+3 from new_wb (to keep 16 visible registers clean)
        for off in 1..=3u32 {
            let slot = (new_wb + off) & 15;
            if (self.window_start & (1 << slot)) != 0 {
                // Determine frame size of the colliding older window by inspecting its a0[31:30]
                let a0 = self.get_ar_at(slot, 0);
                let n_inc = (a0 >> 30) & 3;
                let regs_to_spill = match n_inc {
                    1 => 4u32,
                    2 => 8u32,
                    3 => 12u32,
                    _ => 4u32,
                };
                // Xtensa ABI stores base save area (a0..a3) at [callee_sp - 16],
                // and extra save area (a4..a7 / a4..a11) below caller's sp.
                let next_slot = (slot + n_inc.max(1)) & 15;
                let callee_sp = self.get_ar_at(next_slot, 1);
                let base_save = callee_sp.wrapping_sub(16);
                for i in 0..4u32 {
                    let val = self.get_ar_at(slot, i);
                    self.write32(base_save.wrapping_add(i * 4), val);
                }
                if regs_to_spill > 4 {
                    let caller_sp = self.get_ar_at(slot, 1);
                    let extra_base = caller_sp.wrapping_sub(regs_to_spill * 4);
                    for i in 4..regs_to_spill {
                        let val = self.get_ar_at(slot, i);
                        self.write32(extra_base.wrapping_add((i - 4) * 4), val);
                    }
                }
                self.window_start &= !(1 << slot);
                self.window_spills += 1;
            }
        }
    }

    // Authentic Xtensa WindowUnderflow check & restore on RETW / RETW.N
    pub fn fill_window_for_retw(&mut self, prev_wb: u32, inc: u32, cur_sp: u32) {
        if (self.window_start & (1 << prev_wb)) == 0 {
            let regs_to_fill = inc * 4;
            let base_save = cur_sp.wrapping_sub(16);
            for i in 0..4u32 {
                let val = self.read32(base_save.wrapping_add(i * 4));
                self.set_ar_at(prev_wb, i, val);
            }
            if regs_to_fill > 4 {
                let caller_sp = self.get_ar_at(prev_wb, 1);
                let extra_base = caller_sp.wrapping_sub(regs_to_fill * 4);
                for i in 4..regs_to_fill {
                    let val = self.read32(extra_base.wrapping_add((i - 4) * 4));
                    self.set_ar_at(prev_wb, i, val);
                }
            }
            self.window_start |= 1 << prev_wb;
            self.window_fills += 1;
        }
    }
}
