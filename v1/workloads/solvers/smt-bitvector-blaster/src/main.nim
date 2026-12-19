{.push checks: off.}

import bv_dag, rewriter, aig_cnf, cdcl, instances

proc glorp_heap_reset() {.importc: "glorp_heap_reset".}
proc glorp_unreachable() {.importc: "__builtin_trap", noreturn.}

proc mix64(hIn, x: uint64): uint64 {.inline.} =
  var h = hIn xor x
  h *= 0x100000001b3'u64
  h = h xor (h shr 33)
  h *= 0xff51afd7ed558ccd'u64
  h xor (h shr 33)

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()
  var h = 0xcbf29ce484222325'u64

  var suite = buildBenchmarkSuite()
  for idx in 0 ..< suite.len:
    let origRoot = suite[idx].root
    let numVars = suite[idx].dag.varWidths.len
    var forcedVars = newSeq[uint64](numVars)
    var forcedMask = newSeq[bool](numVars)

    # 1. Word-level algebraic normalization & simplification
    let rw = rewriteAndNormalize(suite[idx].dag, origRoot, forcedVars, forcedMask)

    # 2. Bit-blast simplified DAG to AIG and Tseitin CNF
    let blasted = bitBlastToCnf(suite[idx].dag, rw.root)

    # 3. Solve CNF via CDCL SAT solver
    let satRes = solveCnf(blasted.cnf.numVars, blasted.cnf.clauses)
    if satRes.sat != suite[idx].expectedSat:
      glorp_unreachable()

    # 4. If SAT, reconstruct word-level witness and verify against ORIGINAL un-rewritten BV DAG!
    var env = newSeq[uint64](numVars)
    if satRes.sat:
      for vid in 0 ..< numVars:
        if forcedMask[vid]:
          env[vid] = forcedVars[vid] and widthMask(suite[idx].dag.varWidths[vid])
        else:
          var wVal = 0'u64
          let sbits = blasted.varBitSatIds[vid]
          for k in 0 ..< sbits.len:
            let sv = sbits[k]
            if sv > 0 and int(sv) < satRes.model.len and satRes.model[sv]:
              wVal = wVal or (1'u64 shl k)
          env[vid] = wVal
      let check = evalNode(suite[idx].dag, origRoot, env)
      if check != 1'u64:
        glorp_unreachable()

    h = mix64(h, if satRes.sat: 1'u64 else: 0'u64)
    h = mix64(h, rw.stats.nodesBefore)
    h = mix64(h, rw.stats.nodesAfter)
    h = mix64(h, rw.stats.rulesFired)
    h = mix64(h, rw.stats.substitutions)
    h = mix64(h, blasted.aigGatesCount)
    h = mix64(h, uint64(blasted.cnf.numVars))
    h = mix64(h, uint64(blasted.cnf.clauses.len))
    h = mix64(h, satRes.conflicts)
    h = mix64(h, satRes.decisions)
    h = mix64(h, satRes.learned)
    if satRes.sat:
      for v in env:
        h = mix64(h, v)

  result = h

{.pop.}
