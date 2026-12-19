import values
import shapes
import ic
import bytecode

const
  MAX_REGS*   = 1024
  MAX_FRAMES* = 32

type
  CallFrame* = object
    funcId*: uint32
    pc*: uint32
    regBase*: uint32
    regCount*: uint32

  IgnitionVM* = object
    acc*: JsVal
    regs*: array[MAX_REGS, JsVal]
    regTop*: uint32
    frames*: array[MAX_FRAMES, CallFrame]
    frameDepth*: uint32
    insnExecuted*: uint64
    callsExecuted*: uint64

proc vmReset*(vm: var IgnitionVM) =
  vm.acc = valUndef()
  vm.regTop = 0
  vm.frameDepth = 0
  vm.insnExecuted = 0
  vm.callsExecuted = 0

proc pushCallFrame(vm: var IgnitionVM, img: ptr BytecodeImage, funcId: uint32, callerRegBase: uint32, firstArgReg: uint32, argCount: uint32) =
  if vm.frameDepth >= MAX_FRAMES:
    return
  let fd = addr img.funcs[funcId]
  let newBase = vm.regTop
  let needed = fd.regCount
  if newBase + needed > MAX_REGS:
    return
  # Zero register window then copy arguments into r0..argCount-1
  for i in 0'u32 ..< needed:
    vm.regs[newBase + i] = valUndef()
  for i in 0'u32 ..< argCount:
    if i < needed:
      vm.regs[newBase + i] = vm.regs[callerRegBase + firstArgReg + i]
  vm.regTop = newBase + needed
  let f = addr vm.frames[vm.frameDepth]
  f.funcId = funcId
  f.pc = 0
  f.regBase = newBase
  f.regCount = needed
  inc vm.frameDepth
  inc vm.callsExecuted

proc vmInvoke*(vm: var IgnitionVM, img: ptr BytecodeImage, h: var ObjectHeap, fv: var FeedbackVector,
               entryFunc: uint32, args: openArray[JsVal]): JsVal =
  vm.acc = valUndef()
  vm.regTop = 0
  vm.frameDepth = 0

  let fd = addr img.funcs[entryFunc]
  let needed = fd.regCount
  for i in 0'u32 ..< needed:
    vm.regs[i] = valUndef()
  for i in 0 ..< args.len:
    if uint32(i) < needed:
      vm.regs[i] = args[i]
  vm.regTop = needed
  vm.frames[0] = CallFrame(funcId: entryFunc, pc: 0, regBase: 0, regCount: needed)
  vm.frameDepth = 1
  inc vm.callsExecuted

  var fuel = 600000'u32
  while vm.frameDepth > 0 and fuel > 0:
    dec fuel
    let f = addr vm.frames[vm.frameDepth - 1]
    let fdesc = addr img.funcs[f.funcId]
    if f.pc >= fdesc.codeLen:
      break
    let insn = img.code[fdesc.codeStart + f.pc]
    inc f.pc
    inc vm.insnExecuted
    let rb = f.regBase

    case insn.op
    of opNop:
      discard
    of opLdaZero:
      vm.acc = valSmi(0)
    of opLdaSmi:
      vm.acc = valSmi(insn.imm)
    of opLdaTrue:
      vm.acc = valBool(true)
    of opLdaFalse:
      vm.acc = valBool(false)
    of opLdaNull:
      vm.acc = valNull()
    of opLdaUndefined:
      vm.acc = valUndef()
    of opLdar:
      vm.acc = vm.regs[rb + insn.a]
    of opStar:
      vm.regs[rb + insn.a] = vm.acc
    of opMov:
      vm.regs[rb + insn.b] = vm.regs[rb + insn.a]

    of opCreateEmptyObj:
      let id = h.allocObject(0'u32)
      vm.acc = valObj(id)
    of opCreateObjWithProto:
      let protoVal = vm.regs[rb + insn.a]
      let protoId = if protoVal.kind == vkObj: uint32(protoVal.payload) else: 0'u32
      let id = h.allocObject(protoId)
      vm.acc = valObj(id)
    of opCloneObj:
      let srcVal = vm.regs[rb + insn.a]
      if srcVal.kind == vkObj and srcVal.payload > 0:
        let dstId = h.allocObject(0'u32)
        h.cloneObjectSlots(dstId, uint32(srcVal.payload))
        vm.acc = valObj(dstId)
      else:
        vm.acc = valNull()
    of opCreateArray:
      let id = h.allocArray(uint32(insn.imm))
      vm.acc = valArr(id)

    of opLdaNamedProperty:
      let recv = vm.regs[rb + insn.a]
      if recv.kind == vkObj and recv.payload > 0:
        vm.acc = fv.icLoadNamed(h, insn.c, uint32(recv.payload), insn.b)
      else:
        vm.acc = valUndef()

    of opStaNamedProperty:
      let recv = vm.regs[rb + insn.a]
      if recv.kind == vkObj and recv.payload > 0:
        fv.icStoreNamed(h, insn.c, uint32(recv.payload), insn.b, vm.acc)

    of opLdaKeyedProperty:
      let arrVal = vm.regs[rb + insn.a]
      let idx = int(vm.acc.asInt())
      if arrVal.kind == vkArray and arrVal.payload > 0:
        let aid = uint32(arrVal.payload)
        if idx >= 0 and uint32(idx) < h.arrays[aid].len:
          vm.acc = h.arrays[aid].elems[idx]
        else:
          vm.acc = valUndef()
      else:
        vm.acc = valUndef()

    of opStaKeyedProperty:
      let arrVal = vm.regs[rb + insn.a]
      let idx = int(vm.regs[rb + insn.b].asInt())
      if arrVal.kind == vkArray and arrVal.payload > 0:
        let aid = uint32(arrVal.payload)
        if idx >= 0 and uint32(idx) < h.arrays[aid].len:
          h.arrays[aid].elems[idx] = vm.acc

    of opDeleteProperty:
      let recv = vm.regs[rb + insn.a]
      if recv.kind == vkObj and recv.payload > 0:
        let ok = h.deleteOwnProp(uint32(recv.payload), insn.b)
        vm.acc = valBool(ok)
      else:
        vm.acc = valBool(false)

    of opArrayLen:
      let arrVal = vm.regs[rb + insn.a]
      if arrVal.kind == vkArray and arrVal.payload > 0:
        vm.acc = valSmi(int64(h.arrays[uint32(arrVal.payload)].len))
      else:
        vm.acc = valSmi(0)

    of opAdd:
      vm.acc = valSmi(vm.regs[rb + insn.a].asInt() + vm.acc.asInt())
    of opSub:
      vm.acc = valSmi(vm.regs[rb + insn.a].asInt() - vm.acc.asInt())
    of opMul:
      vm.acc = valSmi(vm.regs[rb + insn.a].asInt() * vm.acc.asInt())
    of opDiv:
      let d = vm.acc.asInt()
      vm.acc = valSmi(if d == 0: 0'i64 else: vm.regs[rb + insn.a].asInt() div d)
    of opMod:
      let d = vm.acc.asInt()
      vm.acc = valSmi(if d == 0: 0'i64 else: vm.regs[rb + insn.a].asInt() mod d)
    of opBitAnd:
      vm.acc = valSmi(vm.regs[rb + insn.a].asInt() and vm.acc.asInt())
    of opBitOr:
      vm.acc = valSmi(vm.regs[rb + insn.a].asInt() or vm.acc.asInt())
    of opBitXor:
      vm.acc = valSmi(vm.regs[rb + insn.a].asInt() xor vm.acc.asInt())
    of opShiftLeft:
      let sh = vm.acc.asInt() and 63
      vm.acc = valSmi(vm.regs[rb + insn.a].asInt() shl sh)
    of opShiftRight:
      let sh = vm.acc.asInt() and 63
      vm.acc = valSmi(vm.regs[rb + insn.a].asInt() shr sh)
    of opAddSmi:
      vm.acc = valSmi(vm.acc.asInt() + insn.imm)
    of opMulSmi:
      vm.acc = valSmi(vm.acc.asInt() * insn.imm)
    of opInc:
      vm.acc = valSmi(vm.acc.asInt() + 1)
    of opDec:
      vm.acc = valSmi(vm.acc.asInt() - 1)
    of opNegate:
      vm.acc = valSmi(-vm.acc.asInt())

    of opTestEqual:
      vm.acc = valBool(vm.regs[rb + insn.a].asInt() == vm.acc.asInt() and vm.regs[rb + insn.a].kind == vm.acc.kind)
    of opTestLessThan:
      vm.acc = valBool(vm.regs[rb + insn.a].asInt() < vm.acc.asInt())
    of opTestLessThanOrEqual:
      vm.acc = valBool(vm.regs[rb + insn.a].asInt() <= vm.acc.asInt())
    of opTestGreaterThan:
      vm.acc = valBool(vm.regs[rb + insn.a].asInt() > vm.acc.asInt())
    of opTestNotNull:
      vm.acc = valBool(vm.acc.kind != vkNull and vm.acc.kind != vkUndefined)

    of opJump:
      f.pc = insn.a
    of opJumpIfTrue:
      if vm.acc.isTruthy():
        f.pc = insn.a
    of opJumpIfFalse:
      if not vm.acc.isTruthy():
        f.pc = insn.a

    of opCallFunc:
      vm.pushCallFrame(img, insn.a, rb, insn.b, insn.c)

    of opReturn:
      let retVal = vm.acc
      vm.regTop = f.regBase
      dec vm.frameDepth
      if vm.frameDepth == 0:
        return retVal
      vm.acc = retVal

  return vm.acc
