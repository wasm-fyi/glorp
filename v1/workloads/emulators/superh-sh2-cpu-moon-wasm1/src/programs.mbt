/// Hitachi SH-2 instruction builder and multi-program workload suite.

fn op_mov_imm(rn : Int, imm : Int) -> UInt {
  0xE000U | ((rn.reinterpret_as_uint() & 15U) << 8) | (imm.reinterpret_as_uint() & 0xFFU)
}

fn op_add_imm(rn : Int, imm : Int) -> UInt {
  0x7000U | ((rn.reinterpret_as_uint() & 15U) << 8) | (imm.reinterpret_as_uint() & 0xFFU)
}

fn op_mov_l_pc(rn : Int, disp_words : UInt) -> UInt {
  0xD000U | ((rn.reinterpret_as_uint() & 15U) << 8) | (disp_words & 0xFFU)
}

fn op_mac_l(rm : Int, rn : Int) -> UInt {
  0x000FU | ((rn.reinterpret_as_uint() & 15U) << 8) | ((rm.reinterpret_as_uint() & 15U) << 4)
}

fn op_dt(rn : Int) -> UInt {
  0x4010U | ((rn.reinterpret_as_uint() & 15U) << 8)
}

fn op_bfs(disp_bytes : Int) -> UInt {
  0x8F00U | ((disp_bytes >> 1).reinterpret_as_uint() & 0xFFU)
}

fn op_shlr(rn : Int) -> UInt { 0x4001U | ((rn.reinterpret_as_uint() & 15U) << 8) }
fn op_movt(rn : Int) -> UInt { 0x0029U | ((rn.reinterpret_as_uint() & 15U) << 8) }

fn op_bsr(disp_bytes : Int) -> UInt {
  0xB000U | ((disp_bytes >> 1).reinterpret_as_uint() & 0xFFFU)
}

fn op_sts_mach(rn : Int) -> UInt { 0x000AU | ((rn.reinterpret_as_uint() & 15U) << 8) }
fn op_sts_macl(rn : Int) -> UInt { 0x001AU | ((rn.reinterpret_as_uint() & 15U) << 8) }
fn op_div0u() -> UInt { 0x0019U } // Wait: 0000 0000 0001 1001 = DIV0U! Let's implement 0x0019 in sh2.mbt too!
fn op_div1(rm : Int, rn : Int) -> UInt { 0x3004U | ((rn.reinterpret_as_uint() & 15U) << 8) | ((rm.reinterpret_as_uint() & 15U) << 4) }
fn op_rotcl(rn : Int) -> UInt { 0x4024U | ((rn.reinterpret_as_uint() & 15U) << 8) }
fn op_shll(rn : Int) -> UInt { 0x4000U | ((rn.reinterpret_as_uint() & 15U) << 8) }
fn op_rts() -> UInt { 0x000BU }
fn op_rte() -> UInt { 0x002BU }
fn op_nop() -> UInt { 0x0009U }
fn op_sleep() -> UInt { 0x001BU }
fn op_trapa(imm : UInt) -> UInt { 0xC300U | (imm & 0xFFU) }
fn op_ldc_gbr(rn : Int) -> UInt { 0x401EU | ((rn.reinterpret_as_uint() & 15U) << 8) }
fn op_ldc_vbr(rn : Int) -> UInt { 0x402EU | ((rn.reinterpret_as_uint() & 15U) << 8) }
fn op_sts_l_pr_dec(rn : Int) -> UInt { 0x4022U | ((rn.reinterpret_as_uint() & 15U) << 8) }
fn op_lds_l_inc_pr(rn : Int) -> UInt { 0x4026U | ((rn.reinterpret_as_uint() & 15U) << 8) }
fn op_swap_w(rm : Int, rn : Int) -> UInt { 0x6009U | ((rn.reinterpret_as_uint() & 15U) << 8) | ((rm.reinterpret_as_uint() & 15U) << 4) }
fn op_xtrct(rm : Int, rn : Int) -> UInt { 0x200DU | ((rn.reinterpret_as_uint() & 15U) << 8) | ((rm.reinterpret_as_uint() & 15U) << 4) }

/// Program 1: 64-element 32x32->64-bit MAC.L dot-product loop using PC-relative literals & DT/BF/S delayed branch
pub fn load_mac_dsp_program(cpu : Sh2Cpu) -> Unit {
  cpu.reset(0x0100U)

  // Populate two 64-element int32 vectors at 0x2000 and 0x3000
  let mut s = 0x9E3779B9U
  for i = 0; i < 64; i = i + 1 {
    s = s * 1664525U + 1013904223U
    let va = (s >> 16).reinterpret_as_int() - 32768
    s = s * 1664525U + 1013904223U
    let vb = (s >> 16).reinterpret_as_int() - 32768
    cpu.bus.write32(0x2000U + (i * 4).reinterpret_as_uint(), va.reinterpret_as_uint())
    cpu.bus.write32(0x3000U + (i * 4).reinterpret_as_uint(), vb.reinterpret_as_uint())
  }

  // Literal pool at 0x0140: [0x2000, 0x3000, 0x00004000]
  cpu.bus.write32(0x0140U, 0x2000U)
  cpu.bus.write32(0x0144U, 0x3000U)
  cpu.bus.write32(0x0148U, 0x4000U)

  // Code at 0x0100:
  let mut p = 0x0100U
  let emit = fn(w : UInt) { cpu.bus.write16(p, w); p = p + 2U }
  // PC-relative loads: addr = ((cur_pc + 4) & ~3) + disp*4
  // At p=0x0100: ((0x0100+4)&~3) = 0x0104 -> disp = (0x0140 - 0x0104)/4 = 15
  emit(op_mov_l_pc(1, 15U)) // 0x0100: R1 = 0x2000
  // At p=0x0102: ((0x0102+4)&~3) = 0x0104 -> disp = (0x0144 - 0x0104)/4 = 16
  emit(op_mov_l_pc(2, 16U)) // 0x0102: R2 = 0x3000
  emit(op_mov_imm(3, 64))   // 0x0104: R3 = 64
  emit(0x0028U)              // 0x0106: CLRMAC (MACH=0, MACL=0)
  // Loop at 0x0108:
  // MAC.L @R1+, @R2+ inside BF/S delay slot!
  emit(op_dt(3))             // 0x0108: R3--; T = (R3 == 0)
  // Target 0x0108 from cur_pc=0x010A: disp_bytes = 0x0108 - (0x010A + 4) = -6
  emit(op_bfs(-6))           // 0x010A: BF/S 0x0108
  emit(op_mac_l(1, 2))       // 0x010C: delay slot executes MAC.L @R1+, @R2+ on all 64 iterations!
  emit(op_sts_mach(4))       // 0x010E: R4 = MACH
  emit(op_sts_macl(5))       // 0x0110: R5 = MACL
  emit(op_sleep())           // 0x0112: HALT
}

/// Program 2: SH-2 32-bit unsigned division loop (DIV0U + 32x DIV1 + ROTCL) + BSR/RTS + TRAPA/RTE + GBR
pub fn load_div_and_trap_program(cpu : Sh2Cpu) -> Unit {
  cpu.reset(0x0100U)

  // Trap handler for TRAPA #32 at VBR + 32*4 = 0x0880 -> code at 0x0500
  cpu.bus.write32(0x0880U, 0x0500U)
  // Literal pool at 0x0200: [0x0800 (VBR), 0x8000 (SP), 0x5000 (GBR), 100000, 37]
  cpu.bus.write32(0x0200U, 0x0800U)
  cpu.bus.write32(0x0204U, 0x8000U)
  cpu.bus.write32(0x0208U, 0x5000U)
  cpu.bus.write32(0x020CU, 100000U)
  cpu.bus.write32(0x0210U, 37U)

  let mut p = 0x0100U
  let emit = fn(w : UInt) { cpu.bus.write16(p, w); p = p + 2U }
  let emit_mov_l = fn(rn : Int, target : UInt) {
    let base = (p + 4U) & 0xFFFFFFFCU
    let disp = (target - base) / 4U
    cpu.bus.write16(p, op_mov_l_pc(rn, disp))
    p = p + 2U
  }

  emit_mov_l(0, 0x0200U)     // R0 = 0x0800 (VBR)
  emit(op_ldc_vbr(0))
  emit_mov_l(15, 0x0204U)    // R15 = 0x8000 (SP)
  emit_mov_l(0, 0x0208U)     // R0 = 0x5000 (GBR)
  emit(op_ldc_gbr(0))

  // Call divide_u32(100000, 37) at 0x0300 via BSR with delay slot setting R2!
  emit_mov_l(1, 0x020CU)     // R1 = 100000 (dividend)
  let bsr_pc = p
  emit(op_bsr(0x0300 - (bsr_pc.reinterpret_as_int() + 4)))
  emit_mov_l(2, 0x0210U)     // delay slot: R2 = 37 (divisor)
  // Save quotient R0 -> R6, trigger TRAPA #32, then exercise SWAP.W & XTRCT & GBR stores
  emit(0x6603U)              // MOV R0, R6 (quotient = 2702)
  emit(op_trapa(32U))        // traps to 0x0500 (increments R7)
  emit(0xC200U)              // MOV.L R0, @(0, GBR)
  emit(op_swap_w(6, 8))      // R8 = SWAP.W(R6)
  emit(op_xtrct(6, 8))       // R8 = XTRCT(R6, R8)
  emit(0xC600U)              // MOV.L @(0, GBR), R0
  emit(op_sleep())

  // Subroutine divide_u32(R1 = dividend, R2 = divisor) -> R0 = quotient at 0x0300:
  p = 0x0300U
  emit(op_sts_l_pr_dec(15))  // save PR on stack
  emit(op_mov_imm(0, 0))     // R0 = 0 (remainder)
  emit(op_div0u())           // M=0, Q=0, T=0
  emit(op_mov_imm(3, 32))    // R3 = 32 bits
  emit(op_shll(1))           // shift MSB of dividend into T
  emit(op_movt(4))           // R4 = T (preserve across DT)
  let div_loop = p
  emit(op_shlr(4))           // restore T from R4[0]
  emit(op_div1(2, 0))        // DIV1 R2, R0
  emit(op_rotcl(1))          // shift T into quotient R1, next MSB into T
  emit(op_movt(4))           // save T in R4
  emit(op_dt(3))             // R3--
  emit(op_bfs(div_loop.reinterpret_as_int() - (p.reinterpret_as_int() + 4)))
  emit(op_nop())             // delay slot
  emit(0x6013U)              // MOV R1, R0 (return quotient in R0)
  emit(op_lds_l_inc_pr(15))  // restore PR
  emit(op_rts())             // delayed return
  emit(op_nop())

  // Trap handler at 0x0500: increments R7, stores R6 to @(4, GBR), returns via RTE
  p = 0x0500U
  emit(op_add_imm(7, 1))
  emit(0x6063U)              // MOV R6, R0
  emit(0xC201U)              // MOV.L R0, @(4, GBR)
  emit(op_rte())
  emit(op_nop())
}
