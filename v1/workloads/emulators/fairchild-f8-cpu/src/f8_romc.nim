# Fairchild F8 5-bit ROMC (ROM Control) state decoder

type
  RomcState* = enum
    rcFetchIncPc0 = 0x00     # Instruction fetch via PC0, PC0 += 1 (4 cycles)
    rcFetchLong = 0x01       # Add DB to PC0 (branch displacement)
    rcReadDc0Inc = 0x02      # Read memory at DC0, DC0 += 1
    rcFetchImm = 0x03        # Read immediate operand via PC0, PC0 += 1
    rcCopyPc1ToPc0 = 0x04    # PC0 <- PC1 (POP / PK)
    rcWriteDc0Inc = 0x05     # Write memory at DC0, DC0 += 1
    rcCopyDc0ToH = 0x06      # H (R10:R11) <- DC0
    rcCopyQToPc1 = 0x07      # PC1 <- Q (R14:R15)
    rcCopyPc0ToPc1 = 0x08    # PC1 <- PC0 (PI / PK)
    rcCopyDc0LowToH = 0x09   # HL <- DC0L
    rcAddAccToDc0 = 0x0A     # DC0 <- DC0 + signed(A) (ADC)
    rcCopyHToDc0 = 0x0B      # DC0 <- H
    rcLoadPc0 = 0x0C         # PC0 <- DB (JMP / PI)
    rcSavePc0ToK = 0x0D      # K <- PC0 (LR K, P)
    rcLoadDc0 = 0x0E         # DC0 <- DB (DCI)
    rcIdle = 0x0F            # Idle / internal ALU

proc romcCycles*(state: RomcState): uint64 {.inline.} =
  case state
  of rcFetchIncPc0: 4'u64
  of rcFetchLong: 6'u64
  of rcReadDc0Inc: 4'u64
  of rcFetchImm: 4'u64
  of rcCopyPc1ToPc0: 4'u64
  of rcWriteDc0Inc: 4'u64
  of rcCopyDc0ToH: 4'u64
  of rcCopyQToPc1: 4'u64
  of rcCopyPc0ToPc1: 4'u64
  of rcCopyDc0LowToH: 4'u64
  of rcAddAccToDc0: 4'u64
  of rcCopyHToDc0: 4'u64
  of rcLoadPc0: 6'u64
  of rcSavePc0ToK: 4'u64
  of rcLoadDc0: 4'u64
  of rcIdle: 2'u64
