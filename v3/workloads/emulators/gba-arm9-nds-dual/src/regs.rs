use bitflags::bitflags;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CpuKind {
    Arm9, // ARM946E-S (ARMv5TE)
    Arm7, // ARM7TDMI (ARMv4T)
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u32)]
pub enum CpuMode {
    User = 0x10,
    Fiq = 0x11,
    Irq = 0x12,
    Supervisor = 0x13,
    Abort = 0x17,
    Undefined = 0x1B,
    System = 0x1F,
}

impl CpuMode {
    #[inline]
    pub fn from_bits(bits: u32) -> Self {
        match bits & 0x1F {
            0x10 => CpuMode::User,
            0x11 => CpuMode::Fiq,
            0x12 => CpuMode::Irq,
            0x13 => CpuMode::Supervisor,
            0x17 => CpuMode::Abort,
            0x1B => CpuMode::Undefined,
            _ => CpuMode::System,
        }
    }

    #[inline]
    pub fn bank_index(self) -> usize {
        match self {
            CpuMode::User | CpuMode::System => 0,
            CpuMode::Fiq => 1,
            CpuMode::Irq => 2,
            CpuMode::Supervisor => 3,
            CpuMode::Abort => 4,
            CpuMode::Undefined => 5,
        }
    }
}

bitflags! {
    #[derive(Clone, Copy, Debug, PartialEq, Eq)]
    pub struct Cpsr: u32 {
        const N = 1 << 31;
        const Z = 1 << 30;
        const C = 1 << 29;
        const V = 1 << 28;
        const Q = 1 << 27;
        const I = 1 << 7;
        const F = 1 << 6;
        const T = 1 << 5;
        const MODE_MASK = 0x1F;
    }
}

impl Cpsr {
    #[inline]
    pub fn mode(self) -> CpuMode {
        CpuMode::from_bits(self.bits() & 0x1F)
    }

    #[inline]
    pub fn set_mode(&mut self, m: CpuMode) {
        *self = Cpsr::from_bits_retain((self.bits() & !0x1F) | (m as u32));
    }

    #[inline]
    pub fn is_thumb(self) -> bool {
        self.contains(Cpsr::T)
    }

    #[inline]
    pub fn irq_disabled(self) -> bool {
        self.contains(Cpsr::I)
    }

    #[inline]
    pub fn set_nz(&mut self, val: u32) {
        self.set(Cpsr::N, (val & 0x8000_0000) != 0);
        self.set(Cpsr::Z, val == 0);
    }
}

#[derive(Clone)]
pub struct ArmCpu {
    pub kind: CpuKind,
    pub r: [u32; 16],
    pub cpsr: Cpsr,
    // Banked r13, r14 for [USR/SYS, FIQ, IRQ, SVC, ABT, UND]
    pub banked_r13: [u32; 6],
    pub banked_r14: [u32; 6],
    // Banked r8..r12 for USR/SYS vs FIQ
    pub banked_r8_12_usr: [u32; 5],
    pub banked_r8_12_fiq: [u32; 5],
    // SPSR for [FIQ=1, IRQ=2, SVC=3, ABT=4, UND=5]
    pub spsr: [Cpsr; 6],
    pub cycles: u64,
    pub instr_count: u64,
    pub halted: bool,
    pub done: bool,
    pub irq_count: u32,
    pub swi_count: u32,
    // CP15 registers (ARM9 only)
    pub cp15_ctrl: u32,
    pub cp15_dtcm_base: u32,
    pub cp15_dtcm_size: u32,
    pub cp15_itcm_size: u32,
}

impl ArmCpu {
    pub fn new(kind: CpuKind, entry: u32, sp: u32) -> Self {
        let mut cpu = Self {
            kind,
            r: [0; 16],
            cpsr: Cpsr::from_bits_retain(CpuMode::System as u32),
            banked_r13: [sp; 6],
            banked_r14: [0; 6],
            banked_r8_12_usr: [0; 5],
            banked_r8_12_fiq: [0; 5],
            spsr: [Cpsr::from_bits_retain(CpuMode::System as u32); 6],
            cycles: 0,
            instr_count: 0,
            halted: false,
            done: false,
            irq_count: 0,
            swi_count: 0,
            cp15_ctrl: 0x0005_2078, // ITCM + DTCM enabled, low vector by default
            cp15_dtcm_base: 0x027C_0000,
            cp15_dtcm_size: 0x4000,
            cp15_itcm_size: 0x8000,
        };
        cpu.r[13] = sp;
        cpu.r[15] = entry;
        // Dedicated IRQ and SVC stacks
        cpu.banked_r13[CpuMode::Irq.bank_index()] = sp.wrapping_sub(0x400);
        cpu.banked_r13[CpuMode::Supervisor.bank_index()] = sp.wrapping_sub(0x800);
        cpu
    }

    #[inline]
    pub fn pc(&self) -> u32 {
        self.r[15]
    }

    pub fn switch_mode(&mut self, new_mode: CpuMode) {
        let old_mode = self.cpsr.mode();
        if old_mode == new_mode {
            return;
        }
        let old_idx = old_mode.bank_index();
        let new_idx = new_mode.bank_index();

        self.banked_r13[old_idx] = self.r[13];
        self.banked_r14[old_idx] = self.r[14];

        if old_mode == CpuMode::Fiq {
            self.banked_r8_12_fiq.copy_from_slice(&self.r[8..13]);
            self.r[8..13].copy_from_slice(&self.banked_r8_12_usr);
        } else if new_mode == CpuMode::Fiq {
            self.banked_r8_12_usr.copy_from_slice(&self.r[8..13]);
            self.r[8..13].copy_from_slice(&self.banked_r8_12_fiq);
        }

        self.r[13] = self.banked_r13[new_idx];
        self.r[14] = self.banked_r14[new_idx];
        self.cpsr.set_mode(new_mode);
    }

    #[inline]
    pub fn current_spsr(&self) -> Cpsr {
        let idx = self.cpsr.mode().bank_index();
        if idx == 0 {
            self.cpsr
        } else {
            self.spsr[idx]
        }
    }

    #[inline]
    pub fn set_current_spsr(&mut self, val: Cpsr) {
        let idx = self.cpsr.mode().bank_index();
        if idx != 0 {
            self.spsr[idx] = val;
        }
    }

    pub fn enter_exception(&mut self, mode: CpuMode, vector: u32, return_addr: u32) {
        let old_cpsr = self.cpsr;
        self.switch_mode(mode);
        self.set_current_spsr(old_cpsr);
        self.r[14] = return_addr;
        self.cpsr.remove(Cpsr::T);
        self.cpsr.insert(Cpsr::I);
        if mode == CpuMode::Fiq {
            self.cpsr.insert(Cpsr::F);
        }
        self.r[15] = vector;
        self.halted = false;
    }

    #[inline]
    pub fn check_cond(&self, cond: u32) -> bool {
        let n = self.cpsr.contains(Cpsr::N);
        let z = self.cpsr.contains(Cpsr::Z);
        let c = self.cpsr.contains(Cpsr::C);
        let v = self.cpsr.contains(Cpsr::V);
        match cond & 0xF {
            0x0 => z,              // EQ
            0x1 => !z,             // NE
            0x2 => c,              // CS / HS
            0x3 => !c,             // CC / LO
            0x4 => n,              // MI
            0x5 => !n,             // PL
            0x6 => v,              // VS
            0x7 => !v,             // VC
            0x8 => c && !z,        // HI
            0x9 => !c || z,        // LS
            0xA => n == v,         // GE
            0xB => n != v,         // LT
            0xC => !z && (n == v), // GT
            0xD => z || (n != v),  // LE
            0xE => true,           // AL
            _ => false,            // NV / unconditional encoding handled separately
        }
    }
}

/// Barrel shifter for immediate-amount shifts (returns (value, carry_out))
#[inline]
pub fn barrel_shift_imm(val: u32, shift_type: u32, amount: u32, carry_in: bool) -> (u32, bool) {
    match shift_type & 3 {
        0 => {
            // LSL
            if amount == 0 {
                (val, carry_in)
            } else {
                let c = ((val >> (32 - amount)) & 1) != 0;
                (val.wrapping_shl(amount), c)
            }
        }
        1 => {
            // LSR
            if amount == 0 {
                // LSR #32
                (0, (val & 0x8000_0000) != 0)
            } else {
                let c = ((val >> (amount - 1)) & 1) != 0;
                (val.wrapping_shr(amount), c)
            }
        }
        2 => {
            // ASR
            if amount == 0 {
                // ASR #32
                let sign = (val & 0x8000_0000) != 0;
                (if sign { 0xFFFF_FFFF } else { 0 }, sign)
            } else {
                let c = ((val >> (amount - 1)) & 1) != 0;
                (((val as i32).wrapping_shr(amount)) as u32, c)
            }
        }
        _ => {
            // ROR / RRX
            if amount == 0 {
                // RRX
                let c = (val & 1) != 0;
                let res = (val >> 1) | if carry_in { 0x8000_0000 } else { 0 };
                (res, c)
            } else {
                let c = ((val >> (amount - 1)) & 1) != 0;
                (val.rotate_right(amount), c)
            }
        }
    }
}

/// Barrel shifter for register-amount shifts (returns (value, carry_out))
#[inline]
pub fn barrel_shift_reg(val: u32, shift_type: u32, amount: u32, carry_in: bool) -> (u32, bool) {
    let amt = amount & 0xFF;
    if amt == 0 {
        return (val, carry_in);
    }
    match shift_type & 3 {
        0 => {
            // LSL
            if amt < 32 {
                (val.wrapping_shl(amt), ((val >> (32 - amt)) & 1) != 0)
            } else if amt == 32 {
                (0, (val & 1) != 0)
            } else {
                (0, false)
            }
        }
        1 => {
            // LSR
            if amt < 32 {
                (val.wrapping_shr(amt), ((val >> (amt - 1)) & 1) != 0)
            } else if amt == 32 {
                (0, (val & 0x8000_0000) != 0)
            } else {
                (0, false)
            }
        }
        2 => {
            // ASR
            if amt < 32 {
                (
                    ((val as i32).wrapping_shr(amt)) as u32,
                    ((val >> (amt - 1)) & 1) != 0,
                )
            } else {
                let sign = (val & 0x8000_0000) != 0;
                (if sign { 0xFFFF_FFFF } else { 0 }, sign)
            }
        }
        _ => {
            // ROR
            let m = amt & 31;
            if m == 0 {
                (val, (val & 0x8000_0000) != 0)
            } else {
                (val.rotate_right(m), ((val >> (m - 1)) & 1) != 0)
            }
        }
    }
}

#[inline]
pub fn add_with_flags(a: u32, b: u32, carry: u32) -> (u32, bool, bool) {
    let sum64 = (a as u64) + (b as u64) + (carry as u64);
    let res = sum64 as u32;
    let c = sum64 > 0xFFFF_FFFF;
    let v = ((!(a ^ b)) & (a ^ res) & 0x8000_0000) != 0;
    (res, c, v)
}

#[inline]
pub fn sub_with_flags(a: u32, b: u32, carry: u32) -> (u32, bool, bool) {
    // a - b - (1 - carry) == a + (!b) + carry
    add_with_flags(a, !b, carry)
}

#[inline]
pub fn saturating_add_i32(a: i32, b: i32) -> (i32, bool) {
    let sum = (a as i64) + (b as i64);
    if sum > i32::MAX as i64 {
        (i32::MAX, true)
    } else if sum < i32::MIN as i64 {
        (i32::MIN, true)
    } else {
        (sum as i32, false)
    }
}

#[inline]
pub fn saturating_sub_i32(a: i32, b: i32) -> (i32, bool) {
    let diff = (a as i64) - (b as i64);
    if diff > i32::MAX as i64 {
        (i32::MAX, true)
    } else if diff < i32::MIN as i64 {
        (i32::MIN, true)
    } else {
        (diff as i32, false)
    }
}
