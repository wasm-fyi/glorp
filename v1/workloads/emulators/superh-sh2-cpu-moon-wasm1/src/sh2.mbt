/// Hitachi SH-2 32-bit RISC CPU core: 16 GPRs, GBR/VBR/PR, 64-bit MACL/MACH,
/// delayed branches, PC-relative literal loads, and non-restoring DIV1 unit.

pub const SR_T : UInt = 0x001U
pub const SR_S : UInt = 0x002U
pub const SR_Q : UInt = 0x100U
pub const SR_M : UInt = 0x200U

pub struct Sh2Cpu {
  r : FixedArray[UInt]
  mut sr : UInt
  mut gbr : UInt
  mut vbr : UInt
  mut mach : UInt
  mut macl : UInt
  mut pr : UInt
  mut pc : UInt
  mut delay_active : Bool
  mut delay_pc : UInt
  mut halted : Bool
  mut cycles : UInt64
  mut delay_slots : UInt
  mut mac_ops : UInt
  mut div_steps : UInt
  bus : Sh2Bus
}

pub fn Sh2Cpu::new() -> Sh2Cpu {
  {
    r: FixedArray::make(16, 0U),
    sr: 0xF0U, // I3..I0 = 15
    gbr: 0U,
    vbr: 0U,
    mach: 0U,
    macl: 0U,
    pr: 0U,
    pc: 0U,
    delay_active: false,
    delay_pc: 0U,
    halted: false,
    cycles: 0UL,
    delay_slots: 0U,
    mac_ops: 0U,
    div_steps: 0U,
    bus: Sh2Bus::new(),
  }
}

pub fn Sh2Cpu::reset(self : Sh2Cpu, entry_pc : UInt) -> Unit {
  for i = 0; i < 16; i = i + 1 {
    self.r[i] = 0U
  }
  self.sr = 0xF0U
  self.gbr = 0U
  self.vbr = 0U
  self.mach = 0U
  self.macl = 0U
  self.pr = 0U
  self.pc = entry_pc
  self.delay_active = false
  self.delay_pc = 0U
  self.halted = false
  self.cycles = 0UL
  self.delay_slots = 0U
  self.mac_ops = 0U
  self.div_steps = 0U
  self.bus.reset()
}

fn sext8(v : UInt) -> UInt {
  let b = v & 0xFFU
  if (b & 0x80U) != 0U { b | 0xFFFFFF00U } else { b }
}

fn sext12(v : UInt) -> UInt {
  let x = v & 0xFFFU
  if (x & 0x800U) != 0U { x | 0xFFFFF000U } else { x }
}

fn Sh2Cpu::t_flag(self : Sh2Cpu) -> UInt {
  self.sr & SR_T
}

fn Sh2Cpu::set_t(self : Sh2Cpu, cond : Bool) -> Unit {
  if cond {
    self.sr = self.sr | SR_T
  } else {
    self.sr = self.sr & (SR_T ^ 0xFFFFFFFFU)
  }
}

fn Sh2Cpu::exec_div1(self : Sh2Cpu, rn : Int, rm : Int) -> Unit {
  self.div_steps = self.div_steps + 1U
  let old_q = (self.sr & SR_Q) != 0U
  let old_m = (self.sr & SR_M) != 0U
  let old_t = (self.sr & SR_T) != 0U

  let mut r_n = self.r[rn]
  let new_q_msb = (r_n & 0x80000000U) != 0U
  r_n = (r_n << 1) | (if old_t { 1U } else { 0U })
  let tmp0 = r_n
  let r_m = self.r[rm]

  let mut q_bit = new_q_msb
  if old_q == old_m {
    r_n = r_n - r_m
    let borrow = r_n > tmp0
    q_bit = if borrow { !q_bit } else { q_bit }
  } else {
    r_n = r_n + r_m
    let carry = r_n < tmp0
    q_bit = if carry { !q_bit } else { q_bit }
  }

  self.r[rn] = r_n
  if q_bit {
    self.sr = self.sr | SR_Q
  } else {
    self.sr = self.sr & (SR_Q ^ 0xFFFFFFFFU)
  }
  self.set_t(q_bit == old_m)
}

pub fn Sh2Cpu::step(self : Sh2Cpu) -> Unit {
  if self.halted {
    return
  }

  let cur_pc = self.pc
  let insn = self.bus.read16(cur_pc)
  self.cycles = self.cycles + 1UL

  let was_delayed = self.delay_active
  let pending_target = self.delay_pc
  if was_delayed {
    self.delay_active = false
    self.delay_slots = self.delay_slots + 1U
  }

  let mut next_pc = cur_pc + 2U
  let n = ((insn >> 8) & 0xFU).reinterpret_as_int()
  let m = ((insn >> 4) & 0xFU).reinterpret_as_int()
  let d4 = insn & 0xFU
  let d8 = insn & 0xFFU
  let top = (insn >> 12) & 0xFU

  match top {
    0x0U => {
      let lo = insn & 0xFFU
      if lo == 0x09U {
        () // NOP
      } else if lo == 0x08U {
        self.set_t(false) // CLRT
      } else if lo == 0x18U {
        self.set_t(true) // SETT
      } else if lo == 0x19U {
        // DIV0U: M=0, Q=0, T=0
        self.sr = self.sr & ((SR_M | SR_Q | SR_T) ^ 0xFFFFFFFFU)
      } else if lo == 0x28U {
        // CLRMAC
        self.mach = 0U
        self.macl = 0U
      } else if lo == 0x29U {
        self.r[n] = self.t_flag() // MOVT Rn
      } else if lo == 0x0BU {
        // RTS (delayed)
        self.delay_active = true
        self.delay_pc = self.pr
      } else if lo == 0x1BU {
        // SLEEP (halt in emulator)
        self.halted = true
        return
      } else if lo == 0x2BU {
        // RTE (delayed): pop PC then SR from R15
        let ret_pc = self.bus.read32(self.r[15])
        self.r[15] = self.r[15] + 4U
        let ret_sr = self.bus.read32(self.r[15]) & 0x3F3U
        self.r[15] = self.r[15] + 4U
        self.sr = ret_sr
        self.delay_active = true
        self.delay_pc = ret_pc
      } else {
        let sub = insn & 0xFU
        match sub {
          0x2U => {
            // STC SR/GBR/VBR, Rn
            if m == 0 { self.r[n] = self.sr }
            else if m == 1 { self.r[n] = self.gbr }
            else if m == 2 { self.r[n] = self.vbr }
          }
          0x4U => self.bus.write8(self.r[n] + self.r[0], self.r[m]) // MOV.B Rm, @(R0, Rn)
          0x5U => self.bus.write16(self.r[n] + self.r[0], self.r[m]) // MOV.W Rm, @(R0, Rn)
          0x6U => self.bus.write32(self.r[n] + self.r[0], self.r[m]) // MOV.L Rm, @(R0, Rn)
          0x7U => self.macl = self.r[n] * self.r[m] // MUL.L Rm, Rn -> MACL
          0xAU => {
            // STS MACH/MACL/PR, Rn
            if m == 0 { self.r[n] = self.mach }
            else if m == 1 { self.r[n] = self.macl }
            else if m == 2 { self.r[n] = self.pr }
          }
          0xCU => self.r[n] = self.bus.read8_sext(self.r[m] + self.r[0]) // MOV.B @(R0, Rm), Rn
          0xDU => self.r[n] = self.bus.read16_sext(self.r[m] + self.r[0]) // MOV.W @(R0, Rm), Rn
          0xEU => self.r[n] = self.bus.read32(self.r[m] + self.r[0]) // MOV.L @(R0, Rm), Rn
          0xFU => {
            // MAC.L @Rm+, @Rn+ (32x32 -> 64-bit accumulate into MACH:MACL)
            let a = self.bus.read32(self.r[m]).reinterpret_as_int().to_int64()
            let b = self.bus.read32(self.r[n]).reinterpret_as_int().to_int64()
            self.r[m] = self.r[m] + 4U
            self.r[n] = self.r[n] + 4U
            let cur = ((self.mach.to_uint64() << 32) | self.macl.to_uint64()).reinterpret_as_int64()
            let prod = a * b
            let sum = cur + prod
            self.mach = (sum.reinterpret_as_uint64() >> 32).to_uint()
            self.macl = (sum.reinterpret_as_uint64() & 0xFFFFFFFFUL).to_uint()
            self.mac_ops = self.mac_ops + 1U
          }
          _ => ()
        }
      }
    }
    0x1U => {
      // MOV.L Rm, @(disp, Rn)
      self.bus.write32(self.r[n] + (d4 * 4U), self.r[m])
    }
    0x2U => {
      let sub = insn & 0xFU
      match sub {
        0x0U => self.bus.write8(self.r[n], self.r[m])
        0x1U => self.bus.write16(self.r[n], self.r[m])
        0x2U => self.bus.write32(self.r[n], self.r[m])
        0x4U => { self.r[n] = self.r[n] - 1U; self.bus.write8(self.r[n], self.r[m]) }
        0x5U => { self.r[n] = self.r[n] - 2U; self.bus.write16(self.r[n], self.r[m]) }
        0x6U => { self.r[n] = self.r[n] - 4U; self.bus.write32(self.r[n], self.r[m]) }
        0x7U => {
          // DIV0S Rm, Rn
          let q = (self.r[n] & 0x80000000U) != 0U
          let m_bit = (self.r[m] & 0x80000000U) != 0U
          if q { self.sr = self.sr | SR_Q } else { self.sr = self.sr & (SR_Q ^ 0xFFFFFFFFU) }
          if m_bit { self.sr = self.sr | SR_M } else { self.sr = self.sr & (SR_M ^ 0xFFFFFFFFU) }
          self.set_t(q != m_bit)
        }
        0x8U => self.set_t((self.r[n] & self.r[m]) == 0U) // TST
        0x9U => self.r[n] = self.r[n] & self.r[m] // AND
        0xAU => self.r[n] = self.r[n] ^ self.r[m] // XOR
        0xBU => self.r[n] = self.r[n] | self.r[m] // OR
        0xDU => self.r[n] = (self.r[m] << 16) | (self.r[n] >> 16) // XTRCT
        0xEU => self.macl = (self.r[n] & 0xFFFFU) * (self.r[m] & 0xFFFFU) // MULU.W
        0xFU => {
          let a = (self.r[n] & 0xFFFFU).reinterpret_as_int()
          let b = (self.r[m] & 0xFFFFU).reinterpret_as_int()
          let sa = if (a & 0x8000) != 0 { a | -65536 } else { a }
          let sb = if (b & 0x8000) != 0 { b | -65536 } else { b }
          self.macl = (sa * sb).reinterpret_as_uint() // MULS.W
        }
        _ => ()
      }
    }
    0x3U => {
      let sub = insn & 0xFU
      match sub {
        0x0U => self.set_t(self.r[n] == self.r[m]) // CMP/EQ
        0x2U => self.set_t(self.r[n] >= self.r[m]) // CMP/HS
        0x3U => self.set_t(self.r[n].reinterpret_as_int() >= self.r[m].reinterpret_as_int()) // CMP/GE
        0x4U => self.exec_div1(n, m) // DIV1 Rm, Rn
        0x5U => {
          // DMULU.L Rm, Rn
          let prod = self.r[n].to_uint64() * self.r[m].to_uint64()
          self.mach = (prod >> 32).to_uint()
          self.macl = (prod & 0xFFFFFFFFUL).to_uint()
          self.mac_ops = self.mac_ops + 1U
        }
        0x6U => self.set_t(self.r[n] > self.r[m]) // CMP/HI
        0x7U => self.set_t(self.r[n].reinterpret_as_int() > self.r[m].reinterpret_as_int()) // CMP/GT
        0x8U => self.r[n] = self.r[n] - self.r[m] // SUB
        0xCU => self.r[n] = self.r[n] + self.r[m] // ADD
        0xDU => {
          // DMULS.L Rm, Rn
          let prod = self.r[n].reinterpret_as_int().to_int64() * self.r[m].reinterpret_as_int().to_int64()
          self.mach = (prod.reinterpret_as_uint64() >> 32).to_uint()
          self.macl = (prod.reinterpret_as_uint64() & 0xFFFFFFFFUL).to_uint()
          self.mac_ops = self.mac_ops + 1U
        }
        _ => ()
      }
    }
    0x4U => {
      let lo = insn & 0xFFU
      match lo {
        0x00U => { self.set_t((self.r[n] & 0x80000000U) != 0U); self.r[n] = self.r[n] << 1 } // SHLL
        0x01U => { self.set_t((self.r[n] & 1U) != 0U); self.r[n] = self.r[n] >> 1 } // SHLR
        0x04U => { self.set_t((self.r[n] & 0x80000000U) != 0U); self.r[n] = (self.r[n] << 1) | (self.r[n] >> 31) } // ROTL
        0x05U => { self.set_t((self.r[n] & 1U) != 0U); self.r[n] = (self.r[n] >> 1) | (self.r[n] << 31) } // ROTR
        0x08U => self.r[n] = self.r[n] << 2 // SHLL2
        0x09U => self.r[n] = self.r[n] >> 2 // SHLR2
        0x10U => { self.r[n] = self.r[n] - 1U; self.set_t(self.r[n] == 0U) } // DT Rn
        0x11U => self.set_t(self.r[n].reinterpret_as_int() >= 0) // CMP/PZ
        0x15U => self.set_t(self.r[n].reinterpret_as_int() > 0) // CMP/PL
        0x18U => self.r[n] = self.r[n] << 8 // SHLL8
        0x19U => self.r[n] = self.r[n] >> 8 // SHLR8
        0x20U => { self.set_t((self.r[n] & 0x80000000U) != 0U); self.r[n] = self.r[n] << 1 } // SHAL
        0x21U => { self.set_t((self.r[n] & 1U) != 0U); self.r[n] = (self.r[n].reinterpret_as_int() >> 1).reinterpret_as_uint() } // SHAR
        0x24U => {
          // ROTCL Rn
          let old_t = self.t_flag()
          self.set_t((self.r[n] & 0x80000000U) != 0U)
          self.r[n] = (self.r[n] << 1) | old_t
        }
        0x25U => {
          // ROTCR Rn
          let old_t = self.t_flag()
          self.set_t((self.r[n] & 1U) != 0U)
          self.r[n] = (self.r[n] >> 1) | (old_t << 31)
        }
        0x28U => self.r[n] = self.r[n] << 16 // SHLL16
        0x29U => self.r[n] = self.r[n] >> 16 // SHLR16
        0x0BU => { // JSR @Rn (delayed)
          self.pr = cur_pc + 4U
          self.delay_active = true
          self.delay_pc = self.r[n]
        }
        0x2BU => { // JMP @Rn (delayed)
          self.delay_active = true
          self.delay_pc = self.r[n]
        }
        0x02U => { self.r[n] = self.r[n] - 4U; self.bus.write32(self.r[n], self.mach) } // STS.L MACH, @-Rn
        0x12U => { self.r[n] = self.r[n] - 4U; self.bus.write32(self.r[n], self.macl) } // STS.L MACL, @-Rn
        0x22U => { self.r[n] = self.r[n] - 4U; self.bus.write32(self.r[n], self.pr) } // STS.L PR, @-Rn
        0x06U => { self.mach = self.bus.read32(self.r[n]); self.r[n] = self.r[n] + 4U } // LDS.L @Rn+, MACH
        0x16U => { self.macl = self.bus.read32(self.r[n]); self.r[n] = self.r[n] + 4U } // LDS.L @Rn+, MACL
        0x26U => { self.pr = self.bus.read32(self.r[n]); self.r[n] = self.r[n] + 4U } // LDS.L @Rn+, PR
        0x0EU => self.sr = self.r[n] & 0x3F3U // LDC Rn, SR
        0x1EU => self.gbr = self.r[n] // LDC Rn, GBR
        0x2EU => self.vbr = self.r[n] // LDC Rn, VBR
        0x0AU => self.mach = self.r[n] // LDS Rn, MACH
        0x1AU => self.macl = self.r[n] // LDS Rn, MACL
        0x2AU => self.pr = self.r[n] // LDS Rn, PR
        _ => {
          if (insn & 0xFFU) == 0x29U { () }
        }
      }
    }
    0x5U => self.r[n] = self.bus.read32(self.r[m] + (d4 * 4U)) // MOV.L @(disp, Rm), Rn
    0x6U => {
      let sub = insn & 0xFU
      match sub {
        0x0U => self.r[n] = self.bus.read8_sext(self.r[m])
        0x1U => self.r[n] = self.bus.read16_sext(self.r[m])
        0x2U => self.r[n] = self.bus.read32(self.r[m])
        0x3U => self.r[n] = self.r[m] // MOV Rm, Rn
        0x4U => { self.r[n] = self.bus.read8_sext(self.r[m]); if n != m { self.r[m] = self.r[m] + 1U } }
        0x5U => { self.r[n] = self.bus.read16_sext(self.r[m]); if n != m { self.r[m] = self.r[m] + 2U } }
        0x6U => { self.r[n] = self.bus.read32(self.r[m]); if n != m { self.r[m] = self.r[m] + 4U } }
        0x7U => self.r[n] = self.r[m] ^ 0xFFFFFFFFU // NOT
        0x8U => self.r[n] = (self.r[m] & 0xFFFF0000U) | ((self.r[m] & 0xFFU) << 8) | ((self.r[m] >> 8) & 0xFFU) // SWAP.B
        0x9U => self.r[n] = (self.r[m] << 16) | (self.r[m] >> 16) // SWAP.W
        0xBU => self.r[n] = (0 - self.r[m].reinterpret_as_int()).reinterpret_as_uint() // NEG
        0xCU => self.r[n] = self.r[m] & 0xFFU // EXTU.B
        0xDU => self.r[n] = self.r[m] & 0xFFFFU // EXTU.W
        0xEU => self.r[n] = sext8(self.r[m]) // EXTS.B
        0xFU => {
          let w = self.r[m] & 0xFFFFU
          self.r[n] = if (w & 0x8000U) != 0U { w | 0xFFFF0000U } else { w } // EXTS.W
        }
        _ => ()
      }
    }
    0x7U => self.r[n] = self.r[n] + sext8(d8) // ADD #imm, Rn
    0x8U => {
      let op8 = (insn >> 8) & 0xFU
      match op8 {
        0x0U => self.bus.write8(self.r[m] + d4, self.r[0]) // MOV.B R0, @(disp, Rm)
        0x1U => self.bus.write16(self.r[m] + (d4 * 2U), self.r[0]) // MOV.W R0, @(disp, Rm)
        0x4U => self.r[0] = self.bus.read8_sext(self.r[m] + d4) // MOV.B @(disp, Rm), R0
        0x5U => self.r[0] = self.bus.read16_sext(self.r[m] + (d4 * 2U)) // MOV.W @(disp, Rm), R0
        0x8U => self.set_t(self.r[0] == sext8(d8)) // CMP/EQ #imm, R0
        0x9U => { if self.t_flag() != 0U { next_pc = cur_pc + 4U + (sext8(d8) << 1) } } // BT disp
        0xBU => { if self.t_flag() == 0U { next_pc = cur_pc + 4U + (sext8(d8) << 1) } } // BF disp
        0xDU => { // BT/S disp (delayed)
          if self.t_flag() != 0U {
            self.delay_active = true
            self.delay_pc = cur_pc + 4U + (sext8(d8) << 1)
          }
        }
        0xFU => { // BF/S disp (delayed)
          if self.t_flag() == 0U {
            self.delay_active = true
            self.delay_pc = cur_pc + 4U + (sext8(d8) << 1)
          }
        }
        _ => ()
      }
    }
    0x9U => {
      // MOV.W @(disp, PC), Rn (PC-relative 16-bit literal load)
      let addr = cur_pc + 4U + (d8 * 2U)
      self.r[n] = self.bus.read16_sext(addr)
    }
    0xAU => {
      // BRA disp12 (delayed)
      self.delay_active = true
      self.delay_pc = cur_pc + 4U + (sext12(insn & 0xFFFU) << 1)
    }
    0xBU => {
      // BSR disp12 (delayed)
      self.pr = cur_pc + 4U
      self.delay_active = true
      self.delay_pc = cur_pc + 4U + (sext12(insn & 0xFFFU) << 1)
    }
    0xCU => {
      let op8 = (insn >> 8) & 0xFU
      match op8 {
        0x0U => self.bus.write8(self.gbr + d8, self.r[0]) // MOV.B R0, @(disp, GBR)
        0x1U => self.bus.write16(self.gbr + (d8 * 2U), self.r[0]) // MOV.W R0, @(disp, GBR)
        0x2U => self.bus.write32(self.gbr + (d8 * 4U), self.r[0]) // MOV.L R0, @(disp, GBR)
        0x3U => { // TRAPA #imm
          self.r[15] = self.r[15] - 4U
          self.bus.write32(self.r[15], self.sr)
          self.r[15] = self.r[15] - 4U
          self.bus.write32(self.r[15], cur_pc + 2U)
          let vec = self.bus.read32(self.vbr + (d8 * 4U))
          next_pc = vec
        }
        0x4U => self.r[0] = self.bus.read8_sext(self.gbr + d8) // MOV.B @(disp, GBR), R0
        0x5U => self.r[0] = self.bus.read16_sext(self.gbr + (d8 * 2U)) // MOV.W @(disp, GBR), R0
        0x6U => self.r[0] = self.bus.read32(self.gbr + (d8 * 4U)) // MOV.L @(disp, GBR), R0
        0x7U => self.r[0] = ((cur_pc + 4U) & 0xFFFFFFFCU) + (d8 * 4U) // MOVA @(disp, PC), R0
        0x8U => self.set_t((self.r[0] & d8) == 0U) // TST #imm, R0
        0x9U => self.r[0] = self.r[0] & d8 // AND #imm, R0
        0xAU => self.r[0] = self.r[0] ^ d8 // XOR #imm, R0
        0xBU => self.r[0] = self.r[0] | d8 // OR #imm, R0
        _ => ()
      }
    }
    0xDU => {
      // MOV.L @(disp, PC), Rn (PC-relative 32-bit literal load, 4-byte aligned base)
      let addr = ((cur_pc + 4U) & 0xFFFFFFFCU) + (d8 * 4U)
      self.r[n] = self.bus.read32(addr)
    }
    0xEU => self.r[n] = sext8(d8) // MOV #imm, Rn
    0xFU => ()
    _ => ()
  }

  if was_delayed {
    self.pc = pending_target
  } else {
    self.pc = next_pc
  }
}

pub fn Sh2Cpu::run(self : Sh2Cpu, max_steps : UInt) -> Unit {
  for _i = 0U; _i < max_steps; _i = _i + 1U {
    if self.halted {
      break
    }
    self.step()
  }
}
