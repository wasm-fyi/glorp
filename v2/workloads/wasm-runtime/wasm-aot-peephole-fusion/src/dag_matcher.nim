import wasm_ir

type
  AddrMatch* = tuple[baseId: int32, disp: uint32]
  LoadWidenMatch* = tuple[matched: bool, fusedOp: OpKind, addrId: int32, align: uint32, offset: uint32]
  LoadSplatMatch* = tuple[matched: bool, fusedOp: OpKind, addrId: int32, align: uint32, offset: uint32]
  ShuffleFoldMatch* = tuple[matched: bool, opA: int32, opB: int32, mask: array[16, uint8]]

proc matchAddr*(g: IrGraph, addrId: int32): AddrMatch =
  let n = g.nodes[addrId]
  if n.op == opI32Add and n.inputs.len == 2:
    let a = g.nodes[n.inputs[0]]
    let b = g.nodes[n.inputs[1]]
    if b.op == opI32Const and b.imm0 >= 0:
      return (n.inputs[0], uint32(b.imm0))
    if a.op == opI32Const and a.imm0 >= 0:
      return (n.inputs[1], uint32(a.imm0))
  (addrId, 0'u32)

proc sameBaseExpr*(g: IrGraph, aId, bId: int32): bool =
  if aId == bId:
    return true
  let a = g.nodes[aId]
  let b = g.nodes[bId]
  a.op == opLocalGet and b.op == opLocalGet and a.imm0 == b.imm0

proc matchLoadWiden*(g: IrGraph, nid: int32): LoadWidenMatch =
  let n = g.nodes[nid]

  # Pattern 1: v128.load64_zero -> i16x8/i32x4/i64x2.extend_low_*
  if n.inputs.len == 1:
    let inner = g.nodes[n.inputs[0]]
    if inner.op == opV128Load64Zero:
      let fused = case n.op
        of opI16x8ExtendLowI8x16S: opV128Load8x8S
        of opI16x8ExtendLowI8x16U: opV128Load8x8U
        of opI32x4ExtendLowI16x8S: opV128Load16x4S
        of opI32x4ExtendLowI16x8U: opV128Load16x4U
        of opI64x2ExtendLowI32x4S: opV128Load32x2S
        of opI64x2ExtendLowI32x4U: opV128Load32x2U
        else: opDrop
      if fused != opDrop:
        return (true, fused, inner.inputs[0], inner.align, inner.offset)

  # Pattern 2: Scalar load + replace_lane chain (8 lanes for 8x8, 4 lanes for 16x4)
  if n.op == opI16x8ReplaceLane and n.lane == 7'u8 and n.inputs.len == 2:
    var cur = nid
    var baseExpr = -1'i32
    var baseOff = 0'u32
    var isSigned = false
    var ok = true
    for k in countdown(7, 0):
      let step = g.nodes[cur]
      if step.op != opI16x8ReplaceLane or step.lane != uint8(k) or step.inputs.len != 2:
        ok = false
        break
      let ld = g.nodes[step.inputs[1]]
      if ld.op != opI32Load8S and ld.op != opI32Load8U:
        ok = false
        break
      if k == 7:
        isSigned = (ld.op == opI32Load8S)
      elif isSigned != (ld.op == opI32Load8S):
        ok = false
        break
      let am = matchAddr(g, ld.inputs[0])
      let effOff = ld.offset + am.disp
      if k == 7:
        if effOff < 7'u32:
          ok = false
          break
        baseExpr = am.baseId
        baseOff = effOff - 7'u32
      else:
        if not sameBaseExpr(g, baseExpr, am.baseId) or effOff != baseOff + uint32(k):
          ok = false
          break
      cur = step.inputs[0]
    if ok:
      return (true, if isSigned: opV128Load8x8S else: opV128Load8x8U, baseExpr, 0'u32, baseOff)

  if n.op == opI32x4ReplaceLane and n.lane == 3'u8 and n.inputs.len == 2:
    var cur = nid
    var baseExpr = -1'i32
    var baseOff = 0'u32
    var isSigned = false
    var ok = true
    for k in countdown(3, 0):
      let step = g.nodes[cur]
      if step.op != opI32x4ReplaceLane or step.lane != uint8(k) or step.inputs.len != 2:
        ok = false
        break
      let ld = g.nodes[step.inputs[1]]
      if ld.op != opI32Load16S and ld.op != opI32Load16U:
        ok = false
        break
      if k == 3:
        isSigned = (ld.op == opI32Load16S)
      elif isSigned != (ld.op == opI32Load16S):
        ok = false
        break
      let am = matchAddr(g, ld.inputs[0])
      let effOff = ld.offset + am.disp
      if k == 3:
        if effOff < 6'u32:
          ok = false
          break
        baseExpr = am.baseId
        baseOff = effOff - 6'u32
      else:
        if not sameBaseExpr(g, baseExpr, am.baseId) or effOff != baseOff + uint32(k * 2):
          ok = false
          break
      cur = step.inputs[0]
    if ok:
      return (true, if isSigned: opV128Load16x4S else: opV128Load16x4U, baseExpr, 1'u32, baseOff)

  (false, opDrop, -1'i32, 0'u32, 0'u32)

proc matchLoadSplat*(g: IrGraph, nid: int32): LoadSplatMatch =
  let n = g.nodes[nid]
  if n.inputs.len != 1:
    return (false, opDrop, -1'i32, 0'u32, 0'u32)
  let ld = g.nodes[n.inputs[0]]
  case n.op
  of opI8x16Splat:
    if ld.op == opI32Load8U or ld.op == opI32Load8S:
      return (true, opV128Load8Splat, ld.inputs[0], ld.align, ld.offset)
  of opI16x8Splat:
    if ld.op == opI32Load16U or ld.op == opI32Load16S:
      return (true, opV128Load16Splat, ld.inputs[0], ld.align, ld.offset)
  of opI32x4Splat:
    if ld.op == opI32Load:
      return (true, opV128Load32Splat, ld.inputs[0], ld.align, ld.offset)
  else:
    discard
  (false, opDrop, -1'i32, 0'u32, 0'u32)

proc isIdentityShuffle*(mask: array[16, uint8]): bool =
  for i in 0 ..< 16:
    if mask[i] != uint8(i):
      return false
  true

proc isSecondArgIdentityShuffle*(mask: array[16, uint8]): bool =
  for i in 0 ..< 16:
    if mask[i] != uint8(16 + i):
      return false
  true

proc matchNestedShuffle*(g: IrGraph, nid: int32): ShuffleFoldMatch =
  let n = g.nodes[nid]
  var emptyMask: array[16, uint8]
  if n.op != opI8x16Shuffle or n.inputs.len != 2:
    return (false, -1'i32, -1'i32, emptyMask)

  let leftId = n.inputs[0]
  let rightId = n.inputs[1]
  let left = g.nodes[leftId]
  let right = g.nodes[rightId]

  # Case A: outer(shuffle(a, b), c) where every lane of outer comes from left OR same source a/b
  if left.op == opI8x16Shuffle and left.inputs.len == 2:
    let a = left.inputs[0]
    let b = left.inputs[1]
    # Check if outer only references left (lanes < 16) or right matches a or b
    var usesRight = false
    for i in 0 ..< 16:
      if n.mask[i] >= 16'u8:
        usesRight = true
        break
    if not usesRight:
      var folded: array[16, uint8]
      for i in 0 ..< 16:
        folded[i] = left.mask[n.mask[i]]
      return (true, a, b, folded)
    elif rightId == a or rightId == b:
      var folded: array[16, uint8]
      for i in 0 ..< 16:
        let idx = n.mask[i]
        if idx < 16'u8:
          folded[i] = left.mask[idx]
        else:
          let lane = idx - 16'u8
          folded[i] = if rightId == a: lane else: (16'u8 + lane)
      return (true, a, b, folded)

  # Case B: outer(c, shuffle(a, b)) where outer only uses right or c matches a/b
  if right.op == opI8x16Shuffle and right.inputs.len == 2:
    let a = right.inputs[0]
    let b = right.inputs[1]
    var usesLeft = false
    for i in 0 ..< 16:
      if n.mask[i] < 16'u8:
        usesLeft = true
        break
    if not usesLeft:
      var folded: array[16, uint8]
      for i in 0 ..< 16:
        folded[i] = right.mask[n.mask[i] - 16'u8]
      return (true, a, b, folded)
    elif leftId == a or leftId == b:
      var folded: array[16, uint8]
      for i in 0 ..< 16:
        let idx = n.mask[i]
        if idx >= 16'u8:
          folded[i] = right.mask[idx - 16'u8]
        else:
          folded[i] = if leftId == a: idx else: (16'u8 + idx)
      return (true, a, b, folded)

  (false, -1'i32, -1'i32, emptyMask)
