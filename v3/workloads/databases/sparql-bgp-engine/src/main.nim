import dict, triple_index, bgp_exec

proc glorp_heap_reset() {.importc, cdecl.}

proc mix64(h, x: uint64): uint64 {.inline.} =
  var z = h xor x
  z = (z xor (z shr 30)) * 0xBF58476D1CE4E5B9'u64
  z = (z xor (z shr 27)) * 0x94D049BB133111EB'u64
  z xor (z shr 31)

proc benchmark*(): uint64 {.exportc, cdecl.} =
  glorp_heap_reset()
  dictReset()
  tripleStoreReset()

  var vocab: PredVocab
  populateRdfKnowledgeGraph(vocab)
  buildAllPermutations()

  let stats = executeAllQueries(vocab)

  var h = stats.digest
  h = mix64(h, (uint64(gNumTerms) shl 32) or uint64(gNumTriples))
  h = mix64(h, (uint64(stats.q1Rows) shl 32) or uint64(stats.q2Rows))
  h = mix64(h, (uint64(stats.q2OptMatched) shl 32) or uint64(stats.q3Rows))
  h = mix64(h, (uint64(stats.q4Rows) shl 32) or uint64(stats.q5CrossCheckRows))
  h
