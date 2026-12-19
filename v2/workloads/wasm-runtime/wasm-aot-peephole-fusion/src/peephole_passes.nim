import wasm_ir, dag_matcher

type
  OptStats* = tuple[
    fusedLoads: int32,
    fusedSplats: int32,
    foldedShuffles: int32,
    foldedSignExts: int32,
    dceEliminated: int32
  ]

proc rewriteReferences(g: var IrGraph, oldId, newId: int32) =
  for i in 0 ..< g.nodes.len:
    if g.nodes[i].dead: continue
    for j in 0 ..< g.nodes[i].inputs.len:
      if g.nodes[i].inputs[j] == oldId:
        g.nodes[i].inputs[j] = newId
  for j in 0 ..< g.roots.len:
    if g.roots[j] == oldId:
      g.roots[j] = newId

proc markReachable(g: var IrGraph, nid: int32, live: var seq[bool]) =
  if live[nid]: return
  live[nid] = true
  for inp in g.nodes[nid].inputs:
    markReachable(g, inp, live)

proc dcePass*(g: var IrGraph): int32 =
  var live = newSeq[bool](g.nodes.len)
  for r in g.roots:
    if not g.nodes[r].dead:
      markReachable(g, r, live)
  var removed = 0'i32
  for i in 0 ..< g.nodes.len:
    if not live[i] and not g.nodes[i].dead:
      g.nodes[i].dead = true
      inc removed
  removed

proc runPeepholePipeline*(g: var IrGraph): OptStats =
  var fusedLoads = 0'i32
  var fusedSplats = 0'i32
  var foldedShuffles = 0'i32
  var foldedSignExts = 0'i32
  var dceEliminated = 0'i32

  for iter in 0 ..< 4:
    var changed = false
    let nCount = g.nodes.len
    for i in 0 ..< nCount:
      if g.nodes[i].dead: continue
      let nid = int32(i)

      # 1. Load+widen fusion
      let lw = matchLoadWiden(g, nid)
      if lw.matched:
        let newId = g.addNode(IrNode(
          op: lw.fusedOp,
          align: lw.align,
          offset: lw.offset,
          inputs: @[lw.addrId]
        ))
        rewriteReferences(g, nid, newId)
        inc fusedLoads
        changed = true
        continue

      # 2. Load+splat fusion
      let ls = matchLoadSplat(g, nid)
      if ls.matched:
        let newId = g.addNode(IrNode(
          op: ls.fusedOp,
          align: ls.align,
          offset: ls.offset,
          inputs: @[ls.addrId]
        ))
        rewriteReferences(g, nid, newId)
        inc fusedSplats
        changed = true
        continue

      # 3. Identity & back-to-back i8x16.shuffle folding
      let n = g.nodes[nid]
      if n.op == opI8x16Shuffle and n.inputs.len == 2:
        if isIdentityShuffle(n.mask):
          rewriteReferences(g, nid, n.inputs[0])
          inc foldedShuffles
          changed = true
          continue
        if isSecondArgIdentityShuffle(n.mask):
          rewriteReferences(g, nid, n.inputs[1])
          inc foldedShuffles
          changed = true
          continue
        let sf = matchNestedShuffle(g, nid)
        if sf.matched:
          let newId = g.addNode(IrNode(
            op: opI8x16Shuffle,
            mask: sf.mask,
            inputs: @[sf.opA, sf.opB]
          ))
          rewriteReferences(g, nid, newId)
          inc foldedShuffles
          changed = true
          continue

      # 4. Sign-extension constant folding
      if n.op == opI32Extend8S and n.inputs.len == 1:
        let inp = g.nodes[n.inputs[0]]
        if inp.op == opI32Const:
          let b = cast[int8](uint8(inp.imm0 and 0xFF'i64))
          let newId = g.addNode(IrNode(op: opI32Const, imm0: int64(b)))
          rewriteReferences(g, nid, newId)
          inc foldedSignExts
          changed = true
          continue
      if n.op == opI32Extend16S and n.inputs.len == 1:
        let inp = g.nodes[n.inputs[0]]
        if inp.op == opI32Const:
          let h = cast[int16](uint16(inp.imm0 and 0xFFFF'i64))
          let newId = g.addNode(IrNode(op: opI32Const, imm0: int64(h)))
          rewriteReferences(g, nid, newId)
          inc foldedSignExts
          changed = true
          continue
      if n.op == opI64Extend32S and n.inputs.len == 1:
        let inp = g.nodes[n.inputs[0]]
        if inp.op == opI64Const:
          let w = cast[int32](uint32(inp.imm0 and 0xFFFFFFFF'i64))
          let newId = g.addNode(IrNode(op: opI64Const, imm0: int64(w)))
          rewriteReferences(g, nid, newId)
          inc foldedSignExts
          changed = true
          continue

    dceEliminated += dcePass(g)
    if not changed:
      break

  (fusedLoads, fusedSplats, foldedShuffles, foldedSignExts, dceEliminated)
