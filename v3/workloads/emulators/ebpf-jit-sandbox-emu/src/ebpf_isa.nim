# Linux 64-bit eBPF ISA Definitions & VM Architectural State
# Exact binary-compatible `struct bpf_insn` (8 bytes) and 11 x 64-bit registers.

const
  BPF_MAX_REGS* = 11
  BPF_STACK_SIZE* = 512
  BPF_MAX_INSNS* = 256
  BPF_MAX_TAIL_CALLS* = 8

  # Instruction classes (bits 0..2 of code)
  BPF_LD* = 0x00'u8
  BPF_LDX* = 0x01'u8
  BPF_ST* = 0x02'u8
  BPF_STX* = 0x03'u8
  BPF_ALU* = 0x04'u8
  BPF_JMP* = 0x05'u8
  BPF_JMP32* = 0x06'u8
  BPF_ALU64* = 0x07'u8

  # Size modifiers (bits 3..4)
  BPF_W* = 0x00'u8
  BPF_H* = 0x08'u8
  BPF_B* = 0x10'u8
  BPF_DW* = 0x18'u8

  # Mode modifiers (bits 5..7)
  BPF_IMM* = 0x00'u8
  BPF_MEM* = 0x60'u8
  BPF_XADD* = 0xC0'u8

  # Source operand (bit 3)
  BPF_K* = 0x00'u8
  BPF_X* = 0x08'u8

  # ALU ops (bits 4..7)
  BPF_ADD* = 0x00'u8
  BPF_SUB* = 0x10'u8
  BPF_MUL* = 0x20'u8
  BPF_DIV* = 0x30'u8
  BPF_OR* = 0x40'u8
  BPF_AND* = 0x50'u8
  BPF_LSH* = 0x60'u8
  BPF_RSH* = 0x70'u8
  BPF_NEG* = 0x80'u8
  BPF_MOD* = 0x90'u8
  BPF_XOR* = 0xA0'u8
  BPF_MOV* = 0xB0'u8
  BPF_ARSH* = 0xC0'u8
  BPF_END* = 0xD0'u8

  # JMP ops (bits 4..7)
  BPF_JA* = 0x00'u8
  BPF_JEQ* = 0x10'u8
  BPF_JGT* = 0x20'u8
  BPF_JGE* = 0x30'u8
  BPF_JSET* = 0x40'u8
  BPF_JNE* = 0x50'u8
  BPF_JSGT* = 0x60'u8
  BPF_JSGE* = 0x70'u8
  BPF_CALL* = 0x80'u8
  BPF_EXIT* = 0x90'u8
  BPF_JLT* = 0xA0'u8
  BPF_JLE* = 0xB0'u8
  BPF_JSLT* = 0xC0'u8
  BPF_JSLE* = 0xD0'u8

  # Helper IDs
  BPF_FUNC_map_lookup_elem* = 1'i32
  BPF_FUNC_map_update_elem* = 2'i32
  BPF_FUNC_tail_call* = 12'i32
  BPF_FUNC_ringbuf_output* = 131'i32
  BPF_FUNC_simd_classify* = 200'i32

  # XDP verdicts
  XDP_ABORTED* = 0'u64
  XDP_DROP* = 1'u64
  XDP_PASS* = 2'u64
  XDP_TX* = 3'u64

type
  BpfInsn* = object
    code*: uint8
    regs*: uint8   # low 4 bits = dst, high 4 bits = src
    off*: int16
    imm*: int32

  XdpMd* = object
    data*: uint32
    dataEnd*: uint32

  BpfVmState* = object
    regs*: array[BPF_MAX_REGS, uint64]
    stack*: array[BPF_STACK_SIZE, uint8]
    xdpMd*: XdpMd
    ctxPtr*: pointer
    insnsExecuted*: uint32
    tailCalls*: uint32
    trapped*: uint32

proc bpfInsn*(code: uint8, dst = 0, src = 0, off: int16 = 0'i16, imm: int32 = 0'i32): BpfInsn {.inline.} =
  BpfInsn(
    code: code,
    regs: uint8((dst and 0x0F) or ((src and 0x0F) shl 4)),
    off: off,
    imm: imm
  )

proc dstReg*(insn: BpfInsn): int {.inline.} =
  int(insn.regs and 0x0F'u8)

proc srcReg*(insn: BpfInsn): int {.inline.} =
  int((insn.regs shr 4) and 0x0F'u8)

proc insnClass*(code: uint8): uint8 {.inline.} =
  code and 0x07'u8

proc insnOp*(code: uint8): uint8 {.inline.} =
  code and 0xF0'u8

proc insnSize*(code: uint8): uint8 {.inline.} =
  code and 0x18'u8

proc insnMode*(code: uint8): uint8 {.inline.} =
  code and 0xE0'u8

proc insnSrc*(code: uint8): uint8 {.inline.} =
  code and 0x08'u8

proc memSizeBytes*(sizeBits: uint8): int32 {.inline.} =
  case sizeBits
  of BPF_B: 1'i32
  of BPF_H: 2'i32
  of BPF_W: 4'i32
  of BPF_DW: 8'i32
  else: 0'i32
