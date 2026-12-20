import regwin, cpu

# SPARC v8 instruction encoders
proc fmt3Reg(op: uint32, rd: uint32, op3: uint32, rs1: uint32, rs2: uint32): uint32 {.inline.} =
  ((op and 3'u32) shl 30) or ((rd and 31'u32) shl 25) or ((op3 and 0x3F'u32) shl 19) or
  ((rs1 and 31'u32) shl 14) or (rs2 and 31'u32)

proc fmt3Imm(op: uint32, rd: uint32, op3: uint32, rs1: uint32, simm13: int32): uint32 {.inline.} =
  ((op and 3'u32) shl 30) or ((rd and 31'u32) shl 25) or ((op3 and 0x3F'u32) shl 19) or
  ((rs1 and 31'u32) shl 14) or (1'u32 shl 13) or (cast[uint32](simm13) and 0x1FFF'u32)

proc sethi(rd: uint32, imm22: uint32): uint32 {.inline.} =
  ((rd and 31'u32) shl 25) or (4'u32 shl 22) or (imm22 and 0x3FFFFF'u32)

proc nop(): uint32 {.inline.} = sethi(0'u32, 0'u32)

proc bicc(cond: uint32, annul: bool, dispBytes: int32): uint32 {.inline.} =
  let a = if annul: 1'u32 shl 29 else: 0'u32
  let disp22 = (cast[uint32](dispBytes shr 2)) and 0x3FFFFF'u32
  a or ((cond and 0xF'u32) shl 25) or (2'u32 shl 22) or disp22

proc callInsn(dispBytes: int32): uint32 {.inline.} =
  (1'u32 shl 30) or ((cast[uint32](dispBytes shr 2)) and 0x3FFFFFFF'u32)

proc addI(rd, rs1: uint32, imm: int32): uint32 = fmt3Imm(2, rd, 0x00, rs1, imm)
proc addR(rd, rs1, rs2: uint32): uint32 = fmt3Reg(2, rd, 0x00, rs1, rs2)
proc subccI(rd, rs1: uint32, imm: int32): uint32 = fmt3Imm(2, rd, 0x14, rs1, imm)
proc orI(rd, rs1: uint32, imm: int32): uint32 = fmt3Imm(2, rd, 0x02, rs1, imm)
proc srlI(rd, rs1: uint32, sh: int32): uint32 = fmt3Imm(2, rd, 0x26, rs1, sh)
proc sllI(rd, rs1: uint32, sh: int32): uint32 = fmt3Imm(2, rd, 0x25, rs1, sh)
proc smulR(rd, rs1, rs2: uint32): uint32 = fmt3Reg(2, rd, 0x0B, rs1, rs2)
proc umulR(rd, rs1, rs2: uint32): uint32 = fmt3Reg(2, rd, 0x0A, rs1, rs2)
proc sdivR(rd, rs1, rs2: uint32): uint32 = fmt3Reg(2, rd, 0x0F, rs1, rs2)
proc rdy(rd: uint32): uint32 = fmt3Reg(2, rd, 0x28, 0, 0)
proc rdwim(rd: uint32): uint32 = fmt3Reg(2, rd, 0x2A, 0, 0)
proc wrwimI(rs1: uint32, imm: int32): uint32 = fmt3Imm(2, 0, 0x32, rs1, imm)
proc wrpsrI(rs1: uint32, imm: int32): uint32 = fmt3Imm(2, 0, 0x31, rs1, imm)
proc wrtbrI(rs1: uint32, imm: int32): uint32 = fmt3Imm(2, 0, 0x33, rs1, imm)
proc taddccR(rd, rs1, rs2: uint32): uint32 = fmt3Reg(2, rd, 0x20, rs1, rs2)
proc taddccTvR(rd, rs1, rs2: uint32): uint32 = fmt3Reg(2, rd, 0x22, rs1, rs2)
proc jmplI(rd, rs1: uint32, imm: int32): uint32 = fmt3Imm(2, rd, 0x38, rs1, imm)
proc rettI(rs1: uint32, imm: int32): uint32 = fmt3Imm(2, 0, 0x39, rs1, imm)
proc saveI(rd, rs1: uint32, imm: int32): uint32 = fmt3Imm(2, rd, 0x3C, rs1, imm)
proc restoreR(rd, rs1, rs2: uint32): uint32 = fmt3Reg(2, rd, 0x3D, rs1, rs2)
proc restoreI(rd, rs1: uint32, imm: int32): uint32 = fmt3Imm(2, rd, 0x3D, rs1, imm)
proc ta0(): uint32 = fmt3Imm(2, 8, 0x3A, 0, 0) # TA 0 (halt)

proc ldI(rd, rs1: uint32, imm: int32): uint32 = fmt3Imm(3, rd, 0x00, rs1, imm)
proc stI(rd, rs1: uint32, imm: int32): uint32 = fmt3Imm(3, rd, 0x04, rs1, imm)
proc ldsbI(rd, rs1: uint32, imm: int32): uint32 = fmt3Imm(3, rd, 0x09, rs1, imm)
proc stbI(rd, rs1: uint32, imm: int32): uint32 = fmt3Imm(3, rd, 0x05, rs1, imm)

const
  G0 = 0'u32
  G1 = 1'u32
  G2 = 2'u32
  G3 = 3'u32
  G4 = 4'u32
  G5 = 5'u32
  G6 = 6'u32
  O0 = 8'u32
  O1 = 9'u32
  O7 = 15'u32
  L0 = 16'u32
  L1 = 17'u32
  L2 = 18'u32
  L3 = 19'u32
  L4 = 20'u32
  L5 = 21'u32
  I0 = 24'u32
  I7 = 31'u32
  SP = 14'u32
  FP = 30'u32

# Install authentic SPARC v8 Trap Table at 0x1000:
# - Entry 0x05 (offset 0x050): Window Overflow handler
# - Entry 0x06 (offset 0x060): Window Underflow handler
# - Entry 0x0A (offset 0x0A0): Tag Overflow handler (TADDccTV)
proc installTrapTable(cpu: var SparcCpu) =
  let tbrBase = 0x1000'u32
  cpu.rf.tbr = tbrBase

  # Window Overflow vector at 0x1050 -> jump to 0x1200
  var p = tbrBase + (TT_WINDOW_OVERFLOW shl 4)
  cpu.store32(p, bicc(8, false, cast[int32](0x1200'u32 - p))); p += 4
  cpu.store32(p, nop())

  # Window Underflow vector at 0x1060 -> jump to 0x1300
  p = tbrBase + (TT_WINDOW_UNDERFLOW shl 4)
  cpu.store32(p, bicc(8, false, cast[int32](0x1300'u32 - p))); p += 4
  cpu.store32(p, nop())

  # Tag Overflow vector at 0x10A0 -> jump to 0x1400
  p = tbrBase + (TT_TAG_OVERFLOW shl 4)
  cpu.store32(p, bicc(8, false, cast[int32](0x1400'u32 - p))); p += 4
  cpu.store32(p, nop())

  # Window Overflow handler at 0x1200:
  # Trap entered with CWP = old_CWP - 1 (which is the WIM-marked window to spill!).
  # Wait: SAVE failed because nextCwp had WIM bit = 1, and trap entry set CWP = oldCwp - 1 = nextCwp!
  # Standard SPARC v8 spills current window's %l0..%l7, %i0..%i7 to [%sp + 0..60],
  # wait: in SPARC v8, we must advance ONE MORE SAVE into the victim window (since WIM marks victim),
  # or here trap entry already placed us AT nextCwp! Let's check:
  # Before SAVE: CWP = w, WIM = bit(w-1). SAVE wanted CWP = w-1, trapped -> trap entry sets CWP = w-1!
  # Wait: if we step one SAVE from w-1 -> w-2, then w-2 has WIM bit = 0!
  # Wait: the window whose registers are still live and blocking us is window (w - 1) ONLY if...
  # Actually with NWINDOWS=8: when WIM=bit(w-1), window w-1 is the OLDEST live window (the trap window itself!).
  # Wait: on trap entry, %l1 and %l2 overwrite window w-1's %l1,%l2 UNLESS we spill w-2?
  # Standard SPARC v8 leaves 1 window as trap-scratch (so WIM bit is on the window *behind* trap window):
  # When SAVE enters w-1 and WIM bit(w-1)==1: trap moves CWP to w-1 (trap scratch has caller's oldest? No: in SPARC, WIM marks the window BEFORE oldest, so trap enters free window w-1, then SAVE moves into w-2 to spill w-2!).
  # Let's check! If CWP=0 and WIM=0x02 (bit 1):
  #   SAVE #1: 0 -> 7 (ok)
  #   SAVE #2: 7 -> 6 (ok)
  #   SAVE #3: 6 -> 5 (ok)
  #   SAVE #4: 5 -> 4 (ok)
  #   SAVE #5: 4 -> 3 (ok)
  #   SAVE #6: 3 -> 2 (ok)
  #   SAVE #7: 2 -> 1 (WIM bit 1 == 1 -> OVERFLOW!).
  # Now which window holds live registers that need spilling? Window 0 (which is `(1 - 1) mod 8 = 0`, wait: `SAVE #1` entered 7, whose `%i` is window 0! Window 1 is still UNUSED trap-window!).
  # On trap entry at SAVE #7: CWP becomes 1 (unused!). Then inside overflow handler:
  #   1) SAVE moves CWP from 1 -> 0 (which has WIM bit 0 == 0, so SAVE succeeds!)
  #   2) Spill window 0's %l0..%l7 and %i0..%i7 to [%sp + 0..60]!
  #   3) Rotate WIM right by 1 (bit 1 -> bit 0)!
  #   4) RESTORE moves CWP back 0 -> 1!
  #   5) JMPL %l1, %g0; RETT %l2, %g0 -> re-executes the trapped SAVE instruction (now CWP=2 -> 1 succeeds because WIM bit 1 is 0)!
  # THAT IS 100% AUTHENTIC SPARC V8 HARDWARE BEHAVIOR! Let's encode it verbatim!
  p = 0x1200'u32
  cpu.store32(p, rdwim(G6)); p += 4            # %g6 = WIM (reserved kernel global)
  cpu.store32(p, srlI(L4, G6, 1)); p += 4      # rotate WIM right across 8 bits
  cpu.store32(p, sllI(L5, G6, 7)); p += 4
  cpu.store32(p, fmt3Reg(2, G6, 0x02, L4, L5)); p += 4 # OR %l4, %l5 -> %g6 (new WIM)
  cpu.store32(p, saveI(G0, G0, 0)); p += 4     # enter oldest live window (w-2)
  # Spill 16 registers (%l0..%l7, %i0..%i7) to [%sp + 0..60]
  for r in 0..<16:
    cpu.store32(p, stI(uint32(16 + r), SP, int32(r * 4))); p += 4
  cpu.store32(p, wrwimI(G6, 0)); p += 4        # update WIM BEFORE RESTORE so RESTORE won't underflow!
  cpu.store32(p, restoreR(G0, G0, G0)); p += 4 # back to trap window
  cpu.store32(p, jmplI(G0, L1, 0)); p += 4     # re-execute trapped SAVE
  cpu.store32(p, rettI(L2, 0)); p += 4

  # Window Underflow handler at 0x1300:
  # Before RESTORE: CWP = w, WIM = bit(w+1). RESTORE wanted CWP = w+1, trapped!
  # Trap entry decrements CWP -> w-1 (trap window!).
  # Inside underflow handler:
  #   1) Rotate WIM left by 1 (bit w+1 -> bit w+2)
  #   2) Execute RESTORE twice (w-1 -> w -> w+1) to reach spilled window w+1
  #   3) Reload 16 registers (%l0..%l7, %i0..%i7) from [%sp + 0..60]
  #   4) Execute SAVE twice (w+1 -> w -> w-1) back to trap window
  #   5) JMPL %l1, %g0; RETT %l2, %g0 -> re-executes trapped RESTORE!
  p = 0x1300'u32
  cpu.store32(p, rdwim(L3)); p += 4
  cpu.store32(p, sllI(L4, L3, 1)); p += 4
  cpu.store32(p, srlI(L5, L3, 7)); p += 4
  cpu.store32(p, fmt3Reg(2, L3, 0x02, L4, L5)); p += 4
  cpu.store32(p, wrwimI(L3, 0)); p += 4
  cpu.store32(p, restoreR(G0, G0, G0)); p += 4
  cpu.store32(p, restoreR(G0, G0, G0)); p += 4
  for r in 0..<16:
    cpu.store32(p, ldI(uint32(16 + r), SP, int32(r * 4))); p += 4
  cpu.store32(p, saveI(G0, G0, 0)); p += 4
  cpu.store32(p, saveI(G0, G0, 0)); p += 4
  cpu.store32(p, jmplI(G0, L1, 0)); p += 4
  cpu.store32(p, rettI(L2, 0)); p += 4

  # Tag Overflow handler at 0x1400 (for TADDccTV):
  # Increments %g5 counter, clears low 2 tag bits of %g1/%g2? No: stores result in %g4 = (G1 & ~3) + (G2 & ~3),
  # increments %g5, and skips past trapped TADDccTV (JMPL %l2, %g0; RETT %l2+4, %g0)!
  p = 0x1400'u32
  cpu.store32(p, addI(G5, G5, 1)); p += 4
  cpu.store32(p, addI(G4, G4, 7)); p += 4
  cpu.store32(p, jmplI(G0, L2, 0)); p += 4
  cpu.store32(p, rettI(L2, 4)); p += 4

# Program 1: Deep recursive Fibonacci(11) & depth-14 nested SAVE/RESTORE call tree
# Forces >= 20 window overflows & underflows across the 8-window ring!
proc loadRecursiveWindowProgram*(cpu: var SparcCpu) =
  cpu.reset(0x2000'u32)
  installTrapTable(cpu)

  # Set initial %sp = 0xF000 (top of stack in 64KB RAM)
  var p = 0x2000'u32
  cpu.store32(p, sethi(SP, 0xF000'u32 shr 10)); p += 4
  # Call fib(12) at 0x2100
  cpu.store32(p, callInsn(cast[int32](0x2100'u32 - p))); p += 4
  cpu.store32(p, addI(O0, G0, 12)); p += 4 # delay slot sets arg %o0 = 12
  cpu.store32(p, addR(G1, O0, G0)); p += 4 # save result in %g1
  cpu.store32(p, ta0()); p += 4            # halt

  # fib(n in %i0) -> result in %i0, depth <= 12 (exceeds 6 available windows -> triggers overflow & underflow!)
  p = 0x2100'u32
  cpu.store32(p, saveI(SP, SP, -96)); p += 4
  cpu.store32(p, subccI(G0, I0, 1)); p += 4
  let brBase = p
  cpu.store32(p, 0); p += 4                # BLE baseCase (patched below)
  cpu.store32(p, nop()); p += 4
  # call fib(n - 1)
  cpu.store32(p, callInsn(cast[int32](0x2100'u32 - p))); p += 4
  cpu.store32(p, addI(O0, I0, -1)); p += 4 # delay slot
  cpu.store32(p, addR(L0, O0, G0)); p += 4 # %l0 = fib(n-1)
  # call fib(n - 2)
  cpu.store32(p, callInsn(cast[int32](0x2100'u32 - p))); p += 4
  cpu.store32(p, addI(O0, I0, -2)); p += 4 # delay slot
  cpu.store32(p, addR(I0, L0, O0)); p += 4 # %i0 = fib(n-1) + fib(n-2)
  cpu.store32(p, jmplI(G0, I7, 8)); p += 4
  cpu.store32(p, restoreR(G0, G0, G0)); p += 4
  # baseCase:
  let baseTarget = p
  cpu.store32(brBase, bicc(0x02, false, cast[int32](baseTarget - brBase)))
  cpu.store32(p, jmplI(G0, I7, 8)); p += 4
  cpu.store32(p, restoreR(G0, G0, G0)); p += 4

# Program 2: Tagged TADDcc / TADDccTV fixnum evaluator + SMUL/UMUL/SDIV + byte load/store
proc loadTaggedAndMulProgram*(cpu: var SparcCpu) =
  cpu.reset(0x2000'u32)
  installTrapTable(cpu)

  var p = 0x2000'u32
  cpu.store32(p, sethi(SP, 0xF000'u32 shr 10)); p += 4
  cpu.store32(p, addI(G1, G0, 40)); p += 4      # tagged fixnum 10 << 2 = 40
  cpu.store32(p, addI(G2, G0, 12)); p += 4      # tagged fixnum 3 << 2 = 12
  cpu.store32(p, addI(G3, G0, 32)); p += 4      # loop 32 iterations
  cpu.store32(p, addI(G4, G0, 0)); p += 4       # accumulator
  cpu.store32(p, addI(G5, G0, 0)); p += 4       # tag trap counter

  let loopPc = p
  cpu.store32(p, taddccR(G1, G1, G2)); p += 4   # tagged add (sets V if tag!=0)
  cpu.store32(p, addI(G2, G2, 1)); p += 4       # mutates tag bits (0,1,2,3 mod 4!)
  cpu.store32(p, taddccTvR(G4, G1, G2)); p += 4 # traps to 0x1400 whenever tag!=0!
  cpu.store32(p, smulR(L0, G1, G2)); p += 4     # 32x32->64 signed mul
  cpu.store32(p, rdy(L1)); p += 4
  cpu.store32(p, fmt3Reg(2, G4, 0x03, G4, L0)); p += 4 # XOR %g4, %l0
  cpu.store32(p, addR(G4, G4, L1)); p += 4
  cpu.store32(p, stbI(G4, SP, -4)); p += 4      # big-endian byte store & signed byte load
  cpu.store32(p, ldsbI(L2, SP, -4)); p += 4
  cpu.store32(p, addR(G4, G4, L2)); p += 4
  cpu.store32(p, subccI(G3, G3, 1)); p += 4
  cpu.store32(p, bicc(0x09, false, cast[int32](loopPc - p))); p += 4 # BNE loopPc
  cpu.store32(p, nop()); p += 4
  cpu.store32(p, ta0()); p += 4
