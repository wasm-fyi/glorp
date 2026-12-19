# MIPS64 R4000 Guest OS Kernel + Software JTLB Refill + 64-bit Workload
import cpu64, jtlb

const
  VA_BOOT*       = 0xFFFFFFFF80001000'u64
  VA_EXC*        = 0xFFFFFFFF80000180'u64
  VA_PGTBL*      = 0xFFFFFFFF80040000'u64 # 128 x 64-bit PTEs for 64 odd/even page pairs
  VA_USER_CODE*  = 0x0000000000100000'u64
  VA_USER_DATA*  = 0x0000000000200000'u64

  PA_BOOT        = 0x01000'u64
  PA_EXC         = 0x00180'u64
  PA_PGTBL       = 0x40000'u64
  PA_USER_CODE   = 0x10000'u64
  PA_USER_DATA   = 0x20000'u64 # 64 pages * 4KiB = 256KiB (0x20000..0x60000) -> wait keep PTs at 0x80000!

  PA_PGTBL_SAFE  = 0xC0000'u64
  VA_PGTBL_SAFE* = 0xFFFFFFFF800C0000'u64

type
  MipsAsm = object
    pa: uint64

proc emit(a: var MipsAsm, cpu: var Mips64Cpu, w: uint32) =
  cpu.writePaU32(a.pa, w)
  a.pa += 4'u64

proc rtype(a: var MipsAsm, cpu: var Mips64Cpu, rs, rt, rd, sa, fn: int) =
  a.emit(cpu, (uint32(rs and 31) shl 21) or (uint32(rt and 31) shl 16) or
              (uint32(rd and 31) shl 11) or (uint32(sa and 31) shl 6) or uint32(fn and 63))

proc itype(a: var MipsAsm, cpu: var Mips64Cpu, op, rs, rt: int, imm: int32) =
  a.emit(cpu, (uint32(op and 63) shl 26) or (uint32(rs and 31) shl 21) or
              (uint32(rt and 31) shl 16) or (uint32(imm) and 0xFFFF'u32))

proc jtype(a: var MipsAsm, cpu: var Mips64Cpu, op: int, targetVa: uint64) =
  a.emit(cpu, (uint32(op and 63) shl 26) or (uint32(targetVa shr 2) and 0x03FFFFFF'u32))

proc cop0(a: var MipsAsm, cpu: var Mips64Cpu, fmt, rt, rd, fn: int) =
  a.emit(cpu, (0x10'u32 shl 26) or (uint32(fmt and 31) shl 21) or (uint32(rt and 31) shl 16) or
              (uint32(rd and 31) shl 11) or uint32(fn and 63))

proc nop(a: var MipsAsm, cpu: var Mips64Cpu) =
  a.emit(cpu, 0'u32)

proc loadGuestSystem*(cpu: var Mips64Cpu) =
  # 1. Populate page table at PA_PGTBL_SAFE (mapped for VPN = 0x200..0x24F -> 80 pages >= 48 JTLB slots!)
  #    plus user code page VPN = 0x100 -> PA_USER_CODE
  #    Entry format: (PFN << 6) | D(4) | V(2) | G(1)
  let codePte = ((PA_USER_CODE shr 12) shl 6) or 7'u64
  cpu.writePaU64(PA_PGTBL_SAFE + 0x100'u64 * 8'u64, codePte)
  cpu.writePaU64(PA_PGTBL_SAFE + 0x101'u64 * 8'u64, codePte + (1'u64 shl 6))

  # Map 112 data pages (VA 0x200000 .. 0x26FFFF) to PA 0x20000 .. 0x8FFFF (56 pairs > 48 JTLB slots!)
  for p in 0'u64 ..< 112'u64:
    let vpn = 0x200'u64 + p
    let pfn = (PA_USER_DATA shr 12) + p
    cpu.writePaU64(PA_PGTBL_SAFE + vpn * 8'u64, (pfn shl 6) or 7'u64)
    # Seed each page with deterministic 64-bit words
    for w in 0'u64 ..< 16'u64:
      cpu.writePaU64((pfn shl 12) + w * 8'u64, ((p + 1'u64) * 0x0101010101010101'u64) xor (w * 17'u64))

  # 2. Boot stub at PA_BOOT (VA_BOOT):
  #    Sets EntryHi ASID=1, Wired=4, EPC=VA_USER_CODE, jumps to user code via ERET!
  #    Also runs a TLBWI + TLBP probe sequence to verify wired JTLB entry.
  var b = MipsAsm(pa: PA_BOOT)
  b.itype(cpu, 0x0F, 0, 26, 0x0010)           # LUI k0, 0x0010 (VA_USER_CODE >> 16)
  b.cop0(cpu, 0x05, 26, CP0_EPC, 0)           # DMTC0 k0 -> EPC
  b.itype(cpu, 0x19, 0, 26, 1)                # DADDIU k0, $0, 1
  b.cop0(cpu, 0x05, 26, CP0_ENTRYHI, 0)       # DMTC0 k0 -> EntryHi (VPN2=0, ASID=1)
  b.itype(cpu, 0x19, 0, 26, 4)                # k0 = 4
  b.cop0(cpu, 0x04, 26, CP0_WIRED, 0)         # MTC0 k0 -> Wired = 4
  # Pre-install user code page pair (VPN 0x100/0x101) into Wired JTLB slot 0
  b.itype(cpu, 0x0F, 0, 26, 0x0010)           # k0 = 0x00100000
  b.itype(cpu, 0x0D, 26, 26, 1)               # ORI k0, k0, 1 (ASID=1)
  b.cop0(cpu, 0x05, 26, CP0_ENTRYHI, 0)       # DMTC0 k0 -> EntryHi
  b.itype(cpu, 0x19, 0, 26, int32(codePte))   # k0 = codePte
  b.cop0(cpu, 0x05, 26, CP0_ENTRYLO0, 0)      # EntryLo0
  b.itype(cpu, 0x19, 26, 26, 64)              # +1 PFN
  b.cop0(cpu, 0x05, 26, CP0_ENTRYLO1, 0)      # EntryLo1
  b.cop0(cpu, 0x04, 0, CP0_INDEX, 0)          # Index = 0
  b.cop0(cpu, 0x10, 0, 0, 0x02)               # TLBWI
  b.cop0(cpu, 0x10, 0, 0, 0x08)               # TLBP (verify wired entry)
  b.cop0(cpu, 0x10, 0, 0, 0x18)               # ERET -> jump to VA_USER_CODE!

  # 3. Exception / JTLB Refill Handler at PA_EXC (0xFFFFFFFF80000180):
  #    Checks Cause.ExcCode: if EXC_SYS (8), increments $s7 and advances EPC += 4;
  #    if TLBL (2) or TLBS (3), looks up even/odd PTE pair from VA_PGTBL_SAFE and executes TLBWR!
  var e = MipsAsm(pa: PA_EXC)
  e.cop0(cpu, 0x01, 26, CP0_CAUSE, 0)         # DMFC0 k0, Cause
  e.rtype(cpu, 0, 26, 26, 2, 0x02)            # SRL k0, k0, 2
  e.itype(cpu, 0x0C, 26, 26, 0x1F)            # ANDI k0, k0, 0x1F (ExcCode)
  e.itype(cpu, 0x19, 0, 27, int32(EXC_SYS))   # k1 = EXC_SYS (8)
  let bneSysPa = e.pa
  e.itype(cpu, 0x05, 26, 27, 0)               # BNE k0, k1, tlb_refill (patched)
  e.nop(cpu)                                  # delay slot
  # Syscall path: $s7 += 1; EPC += 4; ERET
  e.itype(cpu, 0x19, 23, 23, 1)               # DADDIU $s7, $s7, 1
  e.cop0(cpu, 0x01, 26, CP0_EPC, 0)           # DMFC0 k0, EPC
  e.itype(cpu, 0x19, 26, 26, 4)               # DADDIU k0, k0, 4
  e.cop0(cpu, 0x05, 26, CP0_EPC, 0)           # DMTC0 k0, EPC
  e.cop0(cpu, 0x10, 0, 0, 0x18)               # ERET

  # TLB Refill path:
  let refillPa = e.pa
  cpu.writePaU32(bneSysPa, (0x05'u32 shl 26) or (26'u32 shl 21) or (27'u32 shl 16) or
                           (uint32((refillPa - (bneSysPa + 4'u64)) shr 2) and 0xFFFF'u32))

  e.cop0(cpu, 0x01, 26, CP0_BADVADDR, 0)      # DMFC0 k0, BadVAddr
  e.rtype(cpu, 0, 26, 26, 13, 0x3A)           # DSRL k0, k0, 13 (VPN2)
  e.rtype(cpu, 0, 26, 26, 1, 0x38)            # DSLL k0, k0, 1  (even VPN = VPN2*2)
  e.rtype(cpu, 0, 26, 26, 3, 0x38)            # DSLL k0, k0, 3  (*8 bytes/PTE)
  # Load k1 = VA_PGTBL_SAFE (0xFFFFFFFF800C0000 = LUI 0x800C -> sext32)
  e.itype(cpu, 0x0F, 0, 27, -32756)           # LUI k1, 0x800C (sext -> 0xFFFFFFFF800C0000!)
  e.rtype(cpu, 27, 26, 26, 0, 0x2D)           # DADDU k0, k1, k0 (PTE ptr)
  e.itype(cpu, 0x37, 26, 27, 0)               # LD k1, 0(k0) (even PTE)
  e.cop0(cpu, 0x05, 27, CP0_ENTRYLO0, 0)      # DMTC0 k1 -> EntryLo0
  e.itype(cpu, 0x37, 26, 27, 8)               # LD k1, 8(k0) (odd PTE)
  e.cop0(cpu, 0x05, 27, CP0_ENTRYLO1, 0)      # DMTC0 k1 -> EntryLo1
  e.cop0(cpu, 0x10, 0, 0, 0x06)               # TLBWR (write random paired JTLB entry!)
  e.cop0(cpu, 0x10, 0, 0, 0x18)               # ERET

  # 4. User Workload at PA_USER_CODE (VA_USER_CODE = 0x00100000):
  #    Loops 72 iterations touching all 72 pages (forcing > 48-entry JTLB capacity misses!),
  #    executes 64-bit DADD/DMULT/DDIV/DSLL32/DSRA32 + LL/SC + LLD/SCD + JAL/JR delay slots + SYSCALL!
  var u = MipsAsm(pa: PA_USER_CODE)
  u.itype(cpu, 0x19, 0, 16, 0)                # $s0 = i = 0
  u.itype(cpu, 0x19, 0, 17, 112)              # $s1 = limit = 112
  u.itype(cpu, 0x0F, 0, 18, 0x0020)           # $s2 = VA_USER_DATA (0x200000)
  u.itype(cpu, 0x19, 0, 19, 0)                # $s3 = 64-bit accumulator
  u.itype(cpu, 0x19, 0, 23, 0)                # $s7 = syscall counter

  let loopStartVa = VA_USER_CODE + (u.pa - PA_USER_CODE)
  # addr $t0 = $s2 + ($s0 << 12)  (walks 72 consecutive 4KiB pages -> >48 JTLB slots!)
  u.rtype(cpu, 0, 16, 8, 12, 0x38)            # DSLL $t0, $s0, 12
  u.rtype(cpu, 18, 8, 8, 0, 0x2D)             # DADDU $t0, $s2, $t0
  u.itype(cpu, 0x37, 8, 9, 0)                 # LD $t1, 0($t0)
  u.itype(cpu, 0x37, 8, 10, 8)                # LD $t2, 8($t0)

  # 64-bit arithmetic: DMULT + DDIV + DSLL32 + DSRA32
  u.rtype(cpu, 9, 10, 0, 0, 0x1D)             # DMULTU $t1, $t2
  u.rtype(cpu, 0, 0, 11, 0, 0x12)             # MFLO $t3
  u.rtype(cpu, 0, 0, 12, 0, 0x10)             # MFHI $t4
  u.rtype(cpu, 11, 12, 11, 0, 0x2D)           # DADDU $t3, $t3, $t4
  u.itype(cpu, 0x19, 16, 13, 17)              # DADDIU $t5, $s0, 17
  u.rtype(cpu, 11, 13, 0, 0, 0x1E)            # DDIV $t3, $t5
  u.rtype(cpu, 0, 0, 14, 0, 0x12)             # MFLO $t6
  u.rtype(cpu, 0, 14, 14, 3, 0x3C)            # DSLL32 $t6, $t6, 3
  u.rtype(cpu, 0, 14, 14, 5, 0x3F)            # DSRA32 $t6, $t6, 5
  u.rtype(cpu, 19, 14, 19, 0, 0x2D)           # DADDU $s3, $s3, $t6
  u.itype(cpu, 0x3F, 8, 19, 16)               # SD $s3, 16($t0)

  # Atomic 64-bit LLD/SCD and 32-bit LL/SC on $t0 + 24 and $t0 + 32
  u.itype(cpu, 0x34, 8, 15, 24)               # LLD $t7, 24($t0)
  u.itype(cpu, 0x19, 15, 15, 7)               # DADDIU $t7, $t7, 7
  u.itype(cpu, 0x3C, 8, 15, 24)               # SCD $t7, 24($t0)
  u.rtype(cpu, 19, 15, 19, 0, 0x2D)           # DADDU $s3, $s3, $t7

  u.itype(cpu, 0x30, 8, 15, 32)               # LL $t7, 32($t0)
  u.itype(cpu, 0x09, 15, 15, 3)               # ADDIU $t7, $t7, 3
  u.itype(cpu, 0x38, 8, 15, 32)               # SC $t7, 32($t0)

  # Call helper subroutine via JAL with useful instruction in branch delay slot
  let jalPa = u.pa
  u.jtype(cpu, 0x03, 0'u64)                   # JAL sub (patched)
  u.itype(cpu, 0x19, 16, 4, 1)                # delay slot: $a0 = $s0 + 1

  # Periodic SYSCALL every 8 iterations
  u.itype(cpu, 0x0C, 16, 8, 7)                # ANDI $t0, $s0, 7
  let bneSysSkip = u.pa
  u.itype(cpu, 0x05, 8, 0, 2)                 # BNE $t0, $0, +2 (skip syscall)
  u.nop(cpu)
  u.rtype(cpu, 0, 0, 0, 0, 0x0C)              # SYSCALL

  # Loop increment + BNE with delay slot
  u.itype(cpu, 0x19, 16, 16, 1)               # DADDIU $s0, $s0, 1
  let loopOff = int32((int64(loopStartVa) - int64(VA_USER_CODE + (u.pa - PA_USER_CODE) + 4'u64)) div 4)
  u.itype(cpu, 0x05, 16, 17, loopOff)         # BNE $s0, $s1, loopStartVa
  u.nop(cpu)

  # Second pass over first 64 pages (triggers JTLB capacity misses after 112 pages!)
  u.itype(cpu, 0x19, 0, 16, 0)                # $s0 = 0
  u.itype(cpu, 0x19, 0, 17, 64)               # $s1 = 64
  let loop2StartVa = VA_USER_CODE + (u.pa - PA_USER_CODE)
  u.rtype(cpu, 0, 16, 8, 12, 0x38)            # DSLL $t0, $s0, 12
  u.rtype(cpu, 18, 8, 8, 0, 0x2D)             # DADDU $t0, $s2, $t0
  u.itype(cpu, 0x37, 8, 9, 16)                # LD $t1, 16($t0)
  u.rtype(cpu, 19, 9, 19, 0, 0x26)            # XOR $s3, $s3, $t1
  u.itype(cpu, 0x19, 16, 16, 1)               # DADDIU $s0, $s0, 1
  let loop2Off = int32((int64(loop2StartVa) - int64(VA_USER_CODE + (u.pa - PA_USER_CODE) + 4'u64)) div 4)
  u.itype(cpu, 0x05, 16, 17, loop2Off)
  u.nop(cpu)

  # Halt via BREAK 0x7FFF
  u.emit(cpu, (0x7FFF'u32 shl 6) or 0x0D'u32)

  # Subroutine at current PC: $v0 = ($a0 * $a0) ^ 0x5A3C; JR $ra with DADDU in delay slot
  let subVa = VA_USER_CODE + (u.pa - PA_USER_CODE)
  cpu.writePaU32(jalPa, (0x03'u32 shl 26) or (uint32(subVa shr 2) and 0x03FFFFFF'u32))
  u.rtype(cpu, 4, 4, 0, 0, 0x1C)              # DMULT $a0, $a0
  u.rtype(cpu, 0, 0, 2, 0, 0x12)              # MFLO $v0
  u.itype(cpu, 0x0E, 2, 2, 0x5A3C)            # XORI $v0, $v0, 0x5A3C
  u.rtype(cpu, 31, 0, 0, 0, 0x08)             # JR $ra
  u.rtype(cpu, 19, 2, 19, 0, 0x2D)            # delay slot: DADDU $s3, $s3, $v0
  discard bneSysSkip
