use crate::bus::Bus;
use crate::opcodes::{AddrMode, Mnemonic, OPCODES};

pub const FLAG_C: u8 = 0x01;
pub const FLAG_Z: u8 = 0x02;
pub const FLAG_I: u8 = 0x04;
pub const FLAG_D: u8 = 0x08;
pub const FLAG_B: u8 = 0x10;
pub const FLAG_U: u8 = 0x20;
pub const FLAG_V: u8 = 0x40;
pub const FLAG_N: u8 = 0x80;

pub struct Cpu6502 {
    pub a: u8,
    pub x: u8,
    pub y: u8,
    pub sp: u8,
    pub pc: u16,
    pub p: u8,
    pub page_cross_count: u32,
    pub irq_count: u32,
    pub nmi_count: u32,
    pub instr_count: u32,
    nmi_prev: bool,
}

impl Cpu6502 {
    pub const fn new() -> Self {
        Self {
            a: 0,
            x: 0,
            y: 0,
            sp: 0xFD,
            pc: 0,
            p: FLAG_I | FLAG_U,
            page_cross_count: 0,
            irq_count: 0,
            nmi_count: 0,
            instr_count: 0,
            nmi_prev: false,
        }
    }

    pub fn reset(&mut self, bus: &mut Bus) {
        self.a = 0;
        self.x = 0;
        self.y = 0;
        self.sp = 0xFD;
        self.p = FLAG_I | FLAG_U;
        self.page_cross_count = 0;
        self.irq_count = 0;
        self.nmi_count = 0;
        self.instr_count = 0;
        self.nmi_prev = false;
        // 7-cycle reset sequence
        bus.tick_cycle();
        bus.tick_cycle();
        bus.tick_cycle();
        bus.tick_cycle();
        bus.tick_cycle();
        let lo = bus.read(0xFFFC) as u16;
        let hi = bus.read(0xFFFD) as u16;
        self.pc = lo | (hi << 8);
    }

    #[inline]
    fn set_flag(&mut self, flag: u8, cond: bool) {
        if cond {
            self.p |= flag;
        } else {
            self.p &= !flag;
        }
    }

    #[inline]
    fn set_nz(&mut self, val: u8) -> u8 {
        self.set_flag(FLAG_Z, val == 0);
        self.set_flag(FLAG_N, (val & 0x80) != 0);
        val
    }

    #[inline]
    fn fetch_byte(&mut self, bus: &mut Bus) -> u8 {
        let b = bus.read(self.pc);
        self.pc = self.pc.wrapping_add(1);
        b
    }

    #[inline]
    fn fetch_word(&mut self, bus: &mut Bus) -> u16 {
        let lo = self.fetch_byte(bus) as u16;
        let hi = self.fetch_byte(bus) as u16;
        lo | (hi << 8)
    }

    #[inline]
    fn push(&mut self, bus: &mut Bus, val: u8) {
        bus.write(0x0100 | (self.sp as u16), val);
        self.sp = self.sp.wrapping_sub(1);
    }

    #[inline]
    fn pull(&mut self, bus: &mut Bus) -> u8 {
        self.sp = self.sp.wrapping_add(1);
        bus.read(0x0100 | (self.sp as u16))
    }

    fn service_interrupt(&mut self, bus: &mut Bus, vector: u16, is_brk: bool) {
        if !is_brk {
            bus.tick_cycle();
            bus.tick_cycle();
        }
        self.push(bus, (self.pc >> 8) as u8);
        self.push(bus, (self.pc & 0xFF) as u8);
        let status = if is_brk {
            self.p | FLAG_B | FLAG_U
        } else {
            (self.p & !FLAG_B) | FLAG_U
        };
        self.push(bus, status);
        self.set_flag(FLAG_I, true);
        let lo = bus.read(vector) as u16;
        let hi = bus.read(vector + 1) as u16;
        self.pc = lo | (hi << 8);
    }

    fn resolve_addr(&mut self, bus: &mut Bus, mode: AddrMode, page_cross_read: bool) -> (u16, bool) {
        match mode {
            AddrMode::Imp | AddrMode::Acc | AddrMode::Rel => (0, false),
            AddrMode::Imm => {
                let addr = self.pc;
                self.pc = self.pc.wrapping_add(1);
                (addr, false)
            }
            AddrMode::Zp => {
                let zp = self.fetch_byte(bus) as u16;
                (zp, false)
            }
            AddrMode::ZpX => {
                let base = self.fetch_byte(bus);
                let _ = bus.read(base as u16); // internal addition cycle
                (base.wrapping_add(self.x) as u16, false)
            }
            AddrMode::ZpY => {
                let base = self.fetch_byte(bus);
                let _ = bus.read(base as u16);
                (base.wrapping_add(self.y) as u16, false)
            }
            AddrMode::Abs => {
                let addr = self.fetch_word(bus);
                (addr, false)
            }
            AddrMode::AbsX => {
                let base = self.fetch_word(bus);
                let eff = base.wrapping_add(self.x as u16);
                let crossed = (base & 0xFF00) != (eff & 0xFF00);
                if crossed || !page_cross_read {
                    // Dummy read at unfixed page address
                    let _ = bus.read((base & 0xFF00) | (eff & 0x00FF));
                }
                if crossed {
                    self.page_cross_count += 1;
                }
                (eff, crossed)
            }
            AddrMode::AbsY => {
                let base = self.fetch_word(bus);
                let eff = base.wrapping_add(self.y as u16);
                let crossed = (base & 0xFF00) != (eff & 0xFF00);
                if crossed || !page_cross_read {
                    let _ = bus.read((base & 0xFF00) | (eff & 0x00FF));
                }
                if crossed {
                    self.page_cross_count += 1;
                }
                (eff, crossed)
            }
            AddrMode::Ind => {
                let ptr = self.fetch_word(bus);
                let lo = bus.read(ptr) as u16;
                // Authentic NMOS 6502 JMP ($xxFF) page wraparound bug
                let hi_addr = (ptr & 0xFF00) | ((ptr + 1) & 0x00FF);
                let hi = bus.read(hi_addr) as u16;
                (lo | (hi << 8), false)
            }
            AddrMode::IndX => {
                let zp = self.fetch_byte(bus);
                let _ = bus.read(zp as u16);
                let ptr = zp.wrapping_add(self.x);
                let lo = bus.read(ptr as u16) as u16;
                let hi = bus.read(ptr.wrapping_add(1) as u16) as u16;
                (lo | (hi << 8), false)
            }
            AddrMode::IndY => {
                let zp = self.fetch_byte(bus);
                let lo = bus.read(zp as u16) as u16;
                let hi = bus.read(zp.wrapping_add(1) as u16) as u16;
                let base = lo | (hi << 8);
                let eff = base.wrapping_add(self.y as u16);
                let crossed = (base & 0xFF00) != (eff & 0xFF00);
                if crossed || !page_cross_read {
                    let _ = bus.read((base & 0xFF00) | (eff & 0x00FF));
                }
                if crossed {
                    self.page_cross_count += 1;
                }
                (eff, crossed)
            }
        }
    }

    fn adc(&mut self, val: u8) {
        let c = if (self.p & FLAG_C) != 0 { 1u16 } else { 0u16 };
        if (self.p & FLAG_D) != 0 {
            let mut lo = (self.a & 0x0F) as u16 + (val & 0x0F) as u16 + c;
            if lo > 0x09 {
                lo += 0x06;
            }
            let mut hi = (self.a >> 4) as u16 + (val >> 4) as u16 + if lo > 0x0F { 1 } else { 0 };
            let bin = (self.a as u16) + (val as u16) + c;
            self.set_flag(FLAG_Z, (bin & 0xFF) == 0);
            self.set_flag(FLAG_N, (hi & 0x08) != 0);
            let v_chk = (!(self.a ^ val) & (self.a ^ ((hi << 4) as u8))) & 0x80;
            self.set_flag(FLAG_V, v_chk != 0);
            if hi > 0x09 {
                hi += 0x06;
            }
            self.set_flag(FLAG_C, hi > 0x0F);
            self.a = ((hi << 4) as u8 & 0xF0) | ((lo as u8) & 0x0F);
        } else {
            let sum = (self.a as u16) + (val as u16) + c;
            let res = sum as u8;
            self.set_flag(FLAG_C, sum > 0xFF);
            let v = (!(self.a ^ val) & (self.a ^ res)) & 0x80;
            self.set_flag(FLAG_V, v != 0);
            self.a = self.set_nz(res);
        }
    }

    fn sbc(&mut self, val: u8) {
        let borrow = if (self.p & FLAG_C) != 0 { 0i16 } else { 1i16 };
        if (self.p & FLAG_D) != 0 {
            let bin = (self.a as i16) - (val as i16) - borrow;
            let bin8 = bin as u8;
            let mut lo = (self.a & 0x0F) as i16 - (val & 0x0F) as i16 - borrow;
            if lo < 0 {
                lo = ((lo - 6) & 0x0F) - 0x10;
            }
            let mut res = (self.a & 0xF0) as i16 + (lo) - (val & 0xF0) as i16;
            if res < 0 {
                res -= 0x60;
            }
            self.set_flag(FLAG_C, bin >= 0);
            self.set_flag(FLAG_Z, bin8 == 0);
            self.set_flag(FLAG_N, (bin8 & 0x80) != 0);
            let v = ((self.a ^ val) & (self.a ^ bin8)) & 0x80;
            self.set_flag(FLAG_V, v != 0);
            self.a = res as u8;
        } else {
            self.adc(!val);
        }
    }

    #[inline]
    fn cmp(&mut self, reg: u8, val: u8) {
        let diff = (reg as u16).wrapping_sub(val as u16);
        self.set_flag(FLAG_C, reg >= val);
        let _ = self.set_nz(diff as u8);
    }

    fn branch(&mut self, bus: &mut Bus, cond: bool) {
        let offset = self.fetch_byte(bus) as i8;
        if cond {
            bus.tick_cycle(); // branch taken penalty
            let old_pc = self.pc;
            let new_pc = old_pc.wrapping_add(offset as i16 as u16);
            if (old_pc & 0xFF00) != (new_pc & 0xFF00) {
                bus.tick_cycle(); // page cross penalty
                self.page_cross_count += 1;
            }
            self.pc = new_pc;
        }
    }

    pub fn step(&mut self, bus: &mut Bus) -> bool {
        if bus.halt_requested {
            return false;
        }

        // Edge-triggered NMI check
        let nmi_now = bus.nmi_line;
        if nmi_now && !self.nmi_prev {
            self.nmi_prev = true;
            bus.nmi_line = false;
            self.nmi_prev = false;
            self.nmi_count += 1;
            self.service_interrupt(bus, 0xFFFA, false);
            return true;
        }
        self.nmi_prev = nmi_now;

        // Level-triggered IRQ check
        if bus.irq_line && (self.p & FLAG_I) == 0 {
            self.irq_count += 1;
            self.service_interrupt(bus, 0xFFFE, false);
            return true;
        }

        let opcode = self.fetch_byte(bus);
        let info = OPCODES[opcode as usize];
        self.instr_count += 1;

        use AddrMode::*;
        use Mnemonic::*;

        match info.mn {
            Brk => {
                let _ = self.fetch_byte(bus); // signature byte
                self.service_interrupt(bus, 0xFFFE, true);
            }
            Nop => {
                bus.tick_cycle();
            }
            Clc => { bus.tick_cycle(); self.set_flag(FLAG_C, false); }
            Sec => { bus.tick_cycle(); self.set_flag(FLAG_C, true); }
            Cli => { bus.tick_cycle(); self.set_flag(FLAG_I, false); }
            Sei => { bus.tick_cycle(); self.set_flag(FLAG_I, true); }
            Cld => { bus.tick_cycle(); self.set_flag(FLAG_D, false); }
            Sed => { bus.tick_cycle(); self.set_flag(FLAG_D, true); }
            Clv => { bus.tick_cycle(); self.set_flag(FLAG_V, false); }

            Tax => { bus.tick_cycle(); self.x = self.set_nz(self.a); }
            Tay => { bus.tick_cycle(); self.y = self.set_nz(self.a); }
            Txa => { bus.tick_cycle(); self.a = self.set_nz(self.x); }
            Tya => { bus.tick_cycle(); self.a = self.set_nz(self.y); }
            Tsx => { bus.tick_cycle(); self.x = self.set_nz(self.sp); }
            Txs => { bus.tick_cycle(); self.sp = self.x; }

            Inx => { bus.tick_cycle(); self.x = self.set_nz(self.x.wrapping_add(1)); }
            Iny => { bus.tick_cycle(); self.y = self.set_nz(self.y.wrapping_add(1)); }
            Dex => { bus.tick_cycle(); self.x = self.set_nz(self.x.wrapping_sub(1)); }
            Dey => { bus.tick_cycle(); self.y = self.set_nz(self.y.wrapping_sub(1)); }

            Pha => { bus.tick_cycle(); self.push(bus, self.a); }
            Php => { bus.tick_cycle(); self.push(bus, self.p | FLAG_B | FLAG_U); }
            Pla => {
                bus.tick_cycle();
                bus.tick_cycle();
                let v = self.pull(bus);
                self.a = self.set_nz(v);
            }
            Plp => {
                bus.tick_cycle();
                bus.tick_cycle();
                let v = self.pull(bus);
                self.p = (v & !FLAG_B) | FLAG_U;
            }

            Jmp => {
                let (addr, _) = self.resolve_addr(bus, info.mode, false);
                self.pc = addr;
            }
            Jsr => {
                let lo = self.fetch_byte(bus) as u16;
                bus.tick_cycle(); // internal stack prep
                let ret = self.pc; // points to high byte of target
                self.push(bus, (ret >> 8) as u8);
                self.push(bus, (ret & 0xFF) as u8);
                let hi = self.fetch_byte(bus) as u16;
                self.pc = lo | (hi << 8);
            }
            Rts => {
                bus.tick_cycle();
                bus.tick_cycle();
                let lo = self.pull(bus) as u16;
                let hi = self.pull(bus) as u16;
                bus.tick_cycle();
                self.pc = (lo | (hi << 8)).wrapping_add(1);
            }
            Rti => {
                bus.tick_cycle();
                bus.tick_cycle();
                let p = self.pull(bus);
                self.p = (p & !FLAG_B) | FLAG_U;
                let lo = self.pull(bus) as u16;
                let hi = self.pull(bus) as u16;
                self.pc = lo | (hi << 8);
            }

            Bpl => self.branch(bus, (self.p & FLAG_N) == 0),
            Bmi => self.branch(bus, (self.p & FLAG_N) != 0),
            Bvc => self.branch(bus, (self.p & FLAG_V) == 0),
            Bvs => self.branch(bus, (self.p & FLAG_V) != 0),
            Bcc => self.branch(bus, (self.p & FLAG_C) == 0),
            Bcs => self.branch(bus, (self.p & FLAG_C) != 0),
            Bne => self.branch(bus, (self.p & FLAG_Z) == 0),
            Beq => self.branch(bus, (self.p & FLAG_Z) != 0),

            Lda => {
                let (addr, _) = self.resolve_addr(bus, info.mode, info.page_cross);
                let v = bus.read(addr);
                self.a = self.set_nz(v);
            }
            Ldx => {
                let (addr, _) = self.resolve_addr(bus, info.mode, info.page_cross);
                let v = bus.read(addr);
                self.x = self.set_nz(v);
            }
            Ldy => {
                let (addr, _) = self.resolve_addr(bus, info.mode, info.page_cross);
                let v = bus.read(addr);
                self.y = self.set_nz(v);
            }
            Sta => {
                let (addr, _) = self.resolve_addr(bus, info.mode, false);
                bus.write(addr, self.a);
            }
            Stx => {
                let (addr, _) = self.resolve_addr(bus, info.mode, false);
                bus.write(addr, self.x);
            }
            Sty => {
                let (addr, _) = self.resolve_addr(bus, info.mode, false);
                bus.write(addr, self.y);
            }

            Ora => {
                let (addr, _) = self.resolve_addr(bus, info.mode, info.page_cross);
                let v = bus.read(addr);
                self.a = self.set_nz(self.a | v);
            }
            And => {
                let (addr, _) = self.resolve_addr(bus, info.mode, info.page_cross);
                let v = bus.read(addr);
                self.a = self.set_nz(self.a & v);
            }
            Eor => {
                let (addr, _) = self.resolve_addr(bus, info.mode, info.page_cross);
                let v = bus.read(addr);
                self.a = self.set_nz(self.a ^ v);
            }
            Bit => {
                let (addr, _) = self.resolve_addr(bus, info.mode, false);
                let v = bus.read(addr);
                self.set_flag(FLAG_Z, (self.a & v) == 0);
                self.set_flag(FLAG_V, (v & 0x40) != 0);
                self.set_flag(FLAG_N, (v & 0x80) != 0);
            }
            Adc => {
                let (addr, _) = self.resolve_addr(bus, info.mode, info.page_cross);
                let v = bus.read(addr);
                self.adc(v);
            }
            Sbc => {
                let (addr, _) = self.resolve_addr(bus, info.mode, info.page_cross);
                let v = bus.read(addr);
                self.sbc(v);
            }
            Cmp => {
                let (addr, _) = self.resolve_addr(bus, info.mode, info.page_cross);
                let v = bus.read(addr);
                self.cmp(self.a, v);
            }
            Cpx => {
                let (addr, _) = self.resolve_addr(bus, info.mode, false);
                let v = bus.read(addr);
                self.cmp(self.x, v);
            }
            Cpy => {
                let (addr, _) = self.resolve_addr(bus, info.mode, false);
                let v = bus.read(addr);
                self.cmp(self.y, v);
            }

            Asl => {
                if info.mode == Acc {
                    bus.tick_cycle();
                    self.set_flag(FLAG_C, (self.a & 0x80) != 0);
                    self.a = self.set_nz(self.a << 1);
                } else {
                    let (addr, _) = self.resolve_addr(bus, info.mode, false);
                    let v = bus.read(addr);
                    bus.write(addr, v); // RMW dummy write
                    self.set_flag(FLAG_C, (v & 0x80) != 0);
                    let r = self.set_nz(v << 1);
                    bus.write(addr, r);
                }
            }
            Lsr => {
                if info.mode == Acc {
                    bus.tick_cycle();
                    self.set_flag(FLAG_C, (self.a & 0x01) != 0);
                    self.a = self.set_nz(self.a >> 1);
                } else {
                    let (addr, _) = self.resolve_addr(bus, info.mode, false);
                    let v = bus.read(addr);
                    bus.write(addr, v);
                    self.set_flag(FLAG_C, (v & 0x01) != 0);
                    let r = self.set_nz(v >> 1);
                    bus.write(addr, r);
                }
            }
            Rol => {
                let c_in = if (self.p & FLAG_C) != 0 { 1u8 } else { 0u8 };
                if info.mode == Acc {
                    bus.tick_cycle();
                    self.set_flag(FLAG_C, (self.a & 0x80) != 0);
                    self.a = self.set_nz((self.a << 1) | c_in);
                } else {
                    let (addr, _) = self.resolve_addr(bus, info.mode, false);
                    let v = bus.read(addr);
                    bus.write(addr, v);
                    self.set_flag(FLAG_C, (v & 0x80) != 0);
                    let r = self.set_nz((v << 1) | c_in);
                    bus.write(addr, r);
                }
            }
            Ror => {
                let c_in = if (self.p & FLAG_C) != 0 { 0x80u8 } else { 0u8 };
                if info.mode == Acc {
                    bus.tick_cycle();
                    self.set_flag(FLAG_C, (self.a & 0x01) != 0);
                    self.a = self.set_nz((self.a >> 1) | c_in);
                } else {
                    let (addr, _) = self.resolve_addr(bus, info.mode, false);
                    let v = bus.read(addr);
                    bus.write(addr, v);
                    self.set_flag(FLAG_C, (v & 0x01) != 0);
                    let r = self.set_nz((v >> 1) | c_in);
                    bus.write(addr, r);
                }
            }
            Inc => {
                let (addr, _) = self.resolve_addr(bus, info.mode, false);
                let v = bus.read(addr);
                bus.write(addr, v);
                let r = self.set_nz(v.wrapping_add(1));
                bus.write(addr, r);
            }
            Dec => {
                let (addr, _) = self.resolve_addr(bus, info.mode, false);
                let v = bus.read(addr);
                bus.write(addr, v);
                let r = self.set_nz(v.wrapping_sub(1));
                bus.write(addr, r);
            }
            Ill => {
                return false;
            }
        }
        true
    }

    pub fn run(&mut self, bus: &mut Bus, max_instrs: u32) -> u32 {
        let mut n = 0u32;
        while n < max_instrs {
            if !self.step(bus) {
                break;
            }
            n += 1;
        }
        n
    }
}
