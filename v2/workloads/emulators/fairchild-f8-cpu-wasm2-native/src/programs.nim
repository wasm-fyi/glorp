import f8_cpu

proc emitByte(cpu: var F8Cpu, pc: var int, b: uint8) {.inline.} =
  cpu.rom[pc] = b
  pc += 1

proc emit16(cpu: var F8Cpu, pc: var int, v: uint16) {.inline.} =
  cpu.rom[pc] = uint8((v shr 8) and 0xFF'u16)
  cpu.rom[pc + 1] = uint8(v and 0xFF'u16)
  pc += 2

proc loadTestRom*(cpu: var F8Cpu) =
  # Place BCD input table in ROM at 0x0400
  for i in 0..15:
    let d1 = uint8((i * 3 + 1) mod 10)
    let d0 = uint8((i * 7 + 2) mod 10)
    cpu.rom[0x0400 + i] = (d1 shl 4) or d0

  # Subroutine at 0x0200: 16-byte XOR + rotate mix using ISAR octal group 3 (R24..R31)
  var subPc = 0x0200
  emitByte(cpu, subPc, 0x63'u8) # LISU 3 (group 3: R24..R31)
  emitByte(cpu, subPc, 0x68'u8) # LISL 0
  # subLoop @ 0x0202:
  emitByte(cpu, subPc, 0x4C'u8) # LR A, IS
  emitByte(cpu, subPc, 0x13'u8) # SL 1
  emitByte(cpu, subPc, 0x23'u8); emitByte(cpu, subPc, 0x5A'u8) # XI 0x5A
  emitByte(cpu, subPc, 0x5D'u8) # LR IS+, A (stores and auto-inc ISARL)
  emitByte(cpu, subPc, 0x8F'u8); emitByte(cpu, subPc, 0xFA'u8) # BR7 -6 (loops R24..R30, leaves R31)
  emitByte(cpu, subPc, 0x5C'u8) # LR IS, A (R31)
  emitByte(cpu, subPc, 0x1C'u8) # POP (return to caller)

  # Main program at 0x0000
  var pc = 0x0000
  # 1. Fill scratchpad octal group 3 (R24..R31) with seeded bytes using LISU/LISL & auto-inc
  emitByte(cpu, pc, 0x63'u8) # LISU 3
  emitByte(cpu, pc, 0x68'u8) # LISL 0
  emitByte(cpu, pc, 0x71'u8) # LIS 1
  # fillLoop:
  emitByte(cpu, pc, 0x24'u8); emitByte(cpu, pc, 0x13'u8) # AI 0x13
  emitByte(cpu, pc, 0x5D'u8) # LR IS+, A
  emitByte(cpu, pc, 0x8F'u8); emitByte(cpu, pc, 0xFC'u8) # BR7 -4
  emitByte(cpu, pc, 0x5C'u8) # LR IS, A (write R31)

  # 2. Test IS- wraparound within octal group 3 (R31 -> R24 -> R31)
  emitByte(cpu, pc, 0x78'u8) # LIS 8 (loop counter in R0)
  emitByte(cpu, pc, 0x50'u8) # LR R0, A
  emitByte(cpu, pc, 0x70'u8) # LIS 0
  # revLoop:
  emitByte(cpu, pc, 0xCE'u8) # AS IS-
  emitByte(cpu, pc, 0x30'u8) # DS R0
  emitByte(cpu, pc, 0x94'u8); emitByte(cpu, pc, 0xFC'u8) # BNZ -4
  emitByte(cpu, pc, 0xB2'u8) # OUTS 2

  # 3. Call subroutine at 0x0200 via PI
  emitByte(cpu, pc, 0x28'u8); emit16(cpu, pc, 0x0200'u16) # PI 0x0200

  # 4. Split Data Counter (DC0/DC1) block copy & transform: ROM 0x0400 -> RAM 0x2000
  emitByte(cpu, pc, 0x2A'u8); emit16(cpu, pc, 0x0400'u16) # DCI 0x0400 (DC0 = ROM table)
  emitByte(cpu, pc, 0x2C'u8) # XDC (swap to DC1)
  emitByte(cpu, pc, 0x2A'u8); emit16(cpu, pc, 0x2000'u16) # DCI 0x2000 (DC0 = RAM dest)
  emitByte(cpu, pc, 0x2C'u8) # XDC (back to DC0 = ROM table)

  emitByte(cpu, pc, 0x70'u8) # LIS 0 (accumulator for BCD sum in R1)
  emitByte(cpu, pc, 0x51'u8) # LR R1, A
  emitByte(cpu, pc, 0x7F'u8) # LIS 15
  emitByte(cpu, pc, 0x52'u8) # LR R2, A

  # copyLoop:
  emitByte(cpu, pc, 0x16'u8) # LM (A = *DC0++)
  emitByte(cpu, pc, 0x2C'u8) # XDC
  emitByte(cpu, pc, 0x17'u8) # ST (*DC0++ = A)
  emitByte(cpu, pc, 0x2C'u8) # XDC
  emitByte(cpu, pc, 0xD1'u8) # ASD R1 (BCD add A + R1)
  emitByte(cpu, pc, 0x51'u8) # LR R1, A
  emitByte(cpu, pc, 0x32'u8) # DS R2
  emitByte(cpu, pc, 0x94'u8); emitByte(cpu, pc, 0xF7'u8) # BNZ -9

  # 5. Save DC0 in H (R10:R11) and Q (R14:R15), test ADC relative DC0 offset
  emitByte(cpu, pc, 0x11'u8) # LR H, DC
  emitByte(cpu, pc, 0x78'u8) # LIS 8
  emitByte(cpu, pc, 0x8E'u8) # ADC (DC0 += 8)
  emitByte(cpu, pc, 0x0E'u8) # LR Q, DC
  emitByte(cpu, pc, 0x10'u8) # LR DC, H
  emitByte(cpu, pc, 0x89'u8) # AMD (BCD add *DC0++)
  emitByte(cpu, pc, 0xB3'u8) # OUTS 3

  # 6. Status register W <-> J roundtrip and finish
  emitByte(cpu, pc, 0x1E'u8) # LR J, W
  emitByte(cpu, pc, 0x49'u8) # LR A, R9 (J)
  emitByte(cpu, pc, 0xB4'u8) # OUTS 4
  emitByte(cpu, pc, 0x2F'u8) # HALT sentinel
