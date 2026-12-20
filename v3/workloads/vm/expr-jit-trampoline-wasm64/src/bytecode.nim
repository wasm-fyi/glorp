const
  OP_HALT*         = 0'u8
  OP_LOAD_I*       = 1'u8
  OP_LOAD_F*       = 2'u8
  OP_MOV*          = 3'u8
  OP_ADD_I*        = 4'u8
  OP_SUB_I*        = 5'u8
  OP_MUL_I*        = 6'u8
  OP_DIV_I*        = 7'u8
  OP_XOR_I*        = 8'u8
  OP_ADD_IMM*      = 9'u8
  OP_ADD_F*        = 10'u8
  OP_MUL_F*        = 11'u8
  OP_DIV_F*        = 12'u8
  OP_I2F*          = 13'u8
  OP_F2I_SAT*      = 14'u8
  OP_ARR_LD*       = 15'u8
  OP_ARR_ST*       = 16'u8
  OP_BR_LT*        = 17'u8
  OP_BR_GE*        = 18'u8
  OP_JMP*          = 19'u8
  OP_CALL*         = 20'u8
  OP_RET*          = 21'u8
  OP_SUPER_FMA_F*  = 22'u8
  OP_SUPER_INC_LT* = 23'u8

type
  BcInstr* {.importc: "BcInstr", header: "trampoline.h".} = object
    op*: uint8
    a*: uint8
    b*: uint8
    c*: uint8
    imm*: int32

  CallSlot* {.importc: "CallSlot", header: "trampoline.h".} = object
    ret_pc*: uint32
    saved_r1*: int64
    saved_r2*: int64

  OpHandler* = proc(vm: ptr TrampolineVM, ins: ptr BcInstr): uint32 {.cdecl.}
  InstrHook* = proc(vm: ptr TrampolineVM, ins: ptr BcInstr) {.cdecl.}

  TrampolineVM* {.importc: "TrampolineVM", header: "trampoline.h".} = object
    code*: array[256, BcInstr]
    code_len*: uint32
    fconsts*: array[64, float64]
    regs*: array[32, int64]
    fregs*: array[32, float64]
    mem*: array[256, int64]
    frames*: array[32, CallSlot]
    fp*: uint32
    pc*: uint32
    running*: uint8
    steps*: uint64
    op_hist*: array[24, uint64]
    branches_taken*: uint64
    sat_clamps*: uint64
    hook_events*: uint64
    table*: array[24, OpHandler]
    hook*: InstrHook

proc vm_init_fast_table*(vm: ptr TrampolineVM) {.importc, header: "trampoline.h".}
proc vm_patch_profiling_table*(vm: ptr TrampolineVM) {.importc, header: "trampoline.h".}
proc vm_patch_opcode_handler*(vm: ptr TrampolineVM, op: uint8, fn: OpHandler) {.importc, header: "trampoline.h".}
proc vm_set_hook*(vm: ptr TrampolineVM, hk: InstrHook) {.importc, header: "trampoline.h".}
proc vm_fuse_superinstructions*(vm: ptr TrampolineVM): uint32 {.importc, header: "trampoline.h".}
proc vm_execute*(vm: ptr TrampolineVM): int64 {.importc, header: "trampoline.h".}

proc resetVmState*(vm: ptr TrampolineVM) =
  vm.code_len = 0
  vm.fp = 0
  vm.pc = 0
  vm.running = 0
  vm.steps = 0
  vm.branches_taken = 0
  vm.sat_clamps = 0
  vm.hook_events = 0
  for i in 0 ..< 24:
    vm.op_hist[i] = 0
  for i in 0 ..< 32:
    vm.regs[i] = 0
    vm.fregs[i] = 0.0
  for i in 0 ..< 256:
    vm.mem[i] = 0

proc emit*(vm: ptr TrampolineVM, op: uint8, a: uint8 = 0, b: uint8 = 0, c: uint8 = 0, imm: int32 = 0): int32 {.discardable.} =
  let idx = int32(vm.code_len)
  vm.code[idx] = BcInstr(op: op, a: a, b: b, c: c, imm: imm)
  vm.code_len += 1
  result = idx
