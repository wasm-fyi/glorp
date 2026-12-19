type
  ResourceQual* = enum
    rqLinear = 0
    rqAffine = 1
    rqUnrestricted = 2

  ProtoKind* = enum
    pkChannel = 0
    pkFile = 1

  OpKind* = enum
    opAlloc = 0
    opSend = 1
    opRecv = 2
    opWrite = 3
    opClose = 4
    opCapture = 5
    opBranchStart = 6
    opBranchElse = 7
    opBranchJoin = 8

  LinStep* = object
    op*: OpKind
    resSlot*: int32
    qual*: ResourceQual
    proto*: ProtoKind
    pc*: int32

  LinProgram* = object
    steps*: array[24, LinStep]
    len*: int32

proc addStep(p: var LinProgram, op: OpKind, slot: int32, qual: ResourceQual = rqLinear, proto: ProtoKind = pkChannel) =
  if p.len < 24:
    p.steps[p.len] = LinStep(op: op, resSlot: slot, qual: qual, proto: proto, pc: p.len)
    p.len += 1

proc buildProgram*(variant: int32): LinProgram =
  result.len = 0
  case variant
  of 0:
    # Valid linear channel session: Alloc -> Send -> Recv -> Close
    result.addStep(opAlloc, 0, rqLinear, pkChannel)
    result.addStep(opSend, 0)
    result.addStep(opRecv, 0)
    result.addStep(opClose, 0)
  of 1:
    # Valid affine file handle dropped early without Close
    result.addStep(opAlloc, 0, rqAffine, pkFile)
    result.addStep(opWrite, 0)
  of 2:
    # Valid linear branch reconciliation: both branches consume channel 0
    result.addStep(opAlloc, 0, rqLinear, pkChannel)
    result.addStep(opSend, 0)
    result.addStep(opBranchStart, 0)
    result.addStep(opRecv, 0)
    result.addStep(opClose, 0)
    result.addStep(opBranchElse, 0)
    result.addStep(opRecv, 0)
    result.addStep(opClose, 0)
    result.addStep(opBranchJoin, 0)
  of 3:
    # Double-use violation caught via Wasm 3.0 $exn_double_use
    result.addStep(opAlloc, 0, rqLinear, pkChannel)
    result.addStep(opSend, 0)
    result.addStep(opRecv, 0)
    result.addStep(opClose, 0)
    result.addStep(opSend, 0)
  of 4:
    # Resource leak violation caught via $exn_leak + throw_ref
    result.addStep(opAlloc, 0, rqLinear, pkChannel)
    result.addStep(opSend, 0)
    result.addStep(opRecv, 0)
  of 5:
    # Protocol order mismatch ($exn_protocol): Recv before Send
    result.addStep(opAlloc, 0, rqLinear, pkChannel)
    result.addStep(opRecv, 0)
  of 6:
    # Branch delta mismatch ($exn_branch_mismatch): then-branch closes, else-branch forgets
    result.addStep(opAlloc, 0, rqLinear, pkChannel)
    result.addStep(opSend, 0)
    result.addStep(opBranchStart, 0)
    result.addStep(opRecv, 0)
    result.addStep(opClose, 0)
    result.addStep(opBranchElse, 0)
    result.addStep(opRecv, 0)
    result.addStep(opBranchJoin, 0)
  else:
    # Closure capture + double-use check
    result.addStep(opAlloc, 0, rqLinear, pkFile)
    result.addStep(opCapture, 0)
    result.addStep(opWrite, 0)
