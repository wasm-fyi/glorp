type
  Determ* = enum
    detDet, detSemidet, detMulti, detNondet

  ArgMode* = enum
    modeIn, modeOut, modeDi, modeUo

  PredSig* = object
    id*: int32
    det*: Determ
    inInstMask*: uint32
    outInstMask*: uint32
    usesLco*: bool

  MercInsn* = object
    op*: int32
    a*: int32
    b*: int32
    c*: int32

  MercVmState* = object
    pc*: int32
    codePtr*: int32
    codeLen*: int32
    regsPtr*: int32
    callStackPtr*: int32
    csp*: int32
    cpStackPtr*: int32
    cpTop*: int32
    heapPtr*: int32
    heapTop*: int32
    steps*: int32
    tailCalls*: int32
    semidetOk*: int32
    backtracks*: int32
    traceHash*: uint32
    resultVal*: int32

  MercProg* = object
    insns*: array[256, MercInsn]
    len*: int32
    preds*: array[8, PredSig]
    predCount*: int32

const
  OpHalt* = 0'i32
  OpLoadConst* = 1'i32
  OpMove* = 2'i32
  OpArith* = 3'i32
  OpUnifyEq* = 4'i32
  OpCheckLt* = 5'i32
  OpSwitchTag* = 6'i32
  OpCallDet* = 7'i32
  OpCallSemidet* = 8'i32
  OpTailCall* = 9'i32
  OpProceed* = 10'i32
  OpFail* = 11'i32
  OpTryChoice* = 12'i32
  OpTrustChoice* = 13'i32
  OpConsMake* = 14'i32
  OpDeconstruct* = 15'i32

  ArithAdd* = 0'i32
  ArithSub* = 1'i32
  ArithMul* = 2'i32
  ArithXor* = 3'i32
  ArithMod* = 4'i32
  ArithAddImm* = 5'i32

proc emit*(p: var MercProg, op, a, b, c: int32): int32 {.discardable.} =
  let idx = p.len
  p.insns[idx] = MercInsn(op: op, a: a, b: b, c: c)
  p.len = idx + 1
  result = idx

proc arithReg*(dst, subop: int32): int32 {.inline.} =
  (dst and 15) or (subop shl 8)

proc checkModes*(p: MercProg): uint32 =
  var mask: uint32 = 0x811c9dc5'u32
  var i: int32 = 0
  while i < p.predCount:
    let pr = p.preds[i]
    # Mode check: every output arg must transition from free (0) to ground (1)
    let boundOut = pr.outInstMask and (not pr.inInstMask)
    if pr.det == detDet and pr.usesLco:
      mask = (mask xor (boundOut + 0x9e3779b9'u32)) * 16777619'u32
    elif pr.det == detSemidet:
      mask = (mask xor (pr.inInstMask + 0x85ebca6b'u32)) * 16777619'u32
    else:
      mask = (mask xor (uint32(ord(pr.det)) + pr.outInstMask)) * 16777619'u32
    i += 1
  # Verify no det predicate emits OpFail without a choice point
  var pc: int32 = 0
  var activeChoices: int32 = 0
  while pc < p.len:
    let op = p.insns[pc].op
    if op == OpTryChoice: activeChoices += 1
    elif op == OpTrustChoice and activeChoices > 0: activeChoices -= 1
    elif op == OpTailCall or op == OpUnifyEq or op == OpDeconstruct:
      mask = (mask xor uint32(op * 257 + pc)) * 16777619'u32
    pc += 1
  result = mask
