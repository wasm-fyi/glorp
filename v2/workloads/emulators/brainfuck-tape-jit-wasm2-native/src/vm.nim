import ir

const
  TAPE_SIZE* = 30000
  MAX_OUT* = 4096

type
  VmState* = object
    tape*: array[TAPE_SIZE, uint8]
    dp*: int
    outBuf*: array[MAX_OUT, uint8]
    outLen*: int
    steps*: uint64

proc wrapTape(idx: int): int {.inline.} =
  var r = idx mod TAPE_SIZE
  if r < 0: r += TAPE_SIZE
  r

proc resetVm*(vm: var VmState) =
  for i in 0 ..< TAPE_SIZE:
    vm.tape[i] = 0
  vm.dp = 0
  vm.outLen = 0
  vm.steps = 0

proc execIr*(vm: var VmState, prog: IrProgram, input: openArray[uint8], maxSteps: uint64 = 2_000_000): bool =
  var ip = 0
  var inPos = 0
  var steps: uint64 = 0

  while ip < prog.len and steps < maxSteps:
    steps += 1
    let op = prog.ops[ip]
    case op.kind
    of opHalt:
      vm.steps = steps
      return true
    of opAdd:
      vm.tape[vm.dp] = uint8((int32(vm.tape[vm.dp]) + op.arg) and 0xFF)
      ip += 1
    of opMove:
      vm.dp = wrapTape(vm.dp + int(op.arg))
      ip += 1
    of opClear:
      vm.tape[vm.dp] = 0
      ip += 1
    of opMulAdd:
      let cur = int32(vm.tape[vm.dp])
      if cur != 0:
        let dst = wrapTape(vm.dp + int(op.arg))
        let val = (int32(vm.tape[dst]) + cur * int32(op.factor)) and 0xFF
        vm.tape[dst] = uint8(val)
      ip += 1
    of opScan:
      let stride = int(op.arg)
      while vm.tape[vm.dp] != 0'u8:
        vm.dp = wrapTape(vm.dp + stride)
        steps += 1
      ip += 1
    of opJz:
      if vm.tape[vm.dp] == 0'u8:
        ip = int(op.arg)
      else:
        ip += 1
    of opJnz:
      if vm.tape[vm.dp] != 0'u8:
        ip = int(op.arg)
      else:
        ip += 1
    of opOut:
      if vm.outLen < MAX_OUT:
        vm.outBuf[vm.outLen] = vm.tape[vm.dp]
        vm.outLen += 1
      ip += 1
    of opIn:
      if inPos < input.len:
        vm.tape[vm.dp] = input[inPos]
        inPos += 1
      else:
        vm.tape[vm.dp] = 0'u8
      ip += 1

  vm.steps = steps
  false

proc execBaseline*(vm: var VmState, src: string, input: openArray[uint8], maxSteps: uint64 = 5_000_000): bool =
  ## Unoptimized direct Brainfuck interpreter used as semantic correctness oracle
  var jumpMap: array[8192, int32]
  var stack: array[512, int32]
  var sp = 0
  let n = src.len
  if n > 8192: return false
  for i in 0 ..< n:
    if src[i] == '[':
      if sp >= 512: return false
      stack[sp] = int32(i)
      sp += 1
    elif src[i] == ']':
      if sp <= 0: return false
      sp -= 1
      let o = stack[sp]
      jumpMap[o] = int32(i)
      jumpMap[i] = o
  if sp != 0: return false

  var ip = 0
  var inPos = 0
  var steps: uint64 = 0
  while ip < n and steps < maxSteps:
    steps += 1
    case src[ip]
    of '+': vm.tape[vm.dp] = uint8((int32(vm.tape[vm.dp]) + 1) and 0xFF)
    of '-': vm.tape[vm.dp] = uint8((int32(vm.tape[vm.dp]) + 255) and 0xFF)
    of '>': vm.dp = wrapTape(vm.dp + 1)
    of '<': vm.dp = wrapTape(vm.dp - 1)
    of '.':
      if vm.outLen < MAX_OUT:
        vm.outBuf[vm.outLen] = vm.tape[vm.dp]
        vm.outLen += 1
    of ',':
      if inPos < input.len:
        vm.tape[vm.dp] = input[inPos]
        inPos += 1
      else:
        vm.tape[vm.dp] = 0'u8
    of '[':
      if vm.tape[vm.dp] == 0'u8: ip = int(jumpMap[ip])
    of ']':
      if vm.tape[vm.dp] != 0'u8: ip = int(jumpMap[ip])
    else: discard
    ip += 1
  vm.steps = steps
  true
