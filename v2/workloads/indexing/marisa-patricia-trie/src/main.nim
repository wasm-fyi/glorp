import marisa

proc fnv64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc xorshift32(s: var uint32): uint32 {.inline.} =
  var x = s
  x = x xor (x shl 13)
  x = x xor (x shr 17)
  x = x xor (x shl 5)
  s = x
  x

proc buildDictionary(): seq[string] =
  const namespaces = [
    "std::collections::hash_map::",
    "std::collections::btree_map::",
    "std::sync::atomic::Ordering::",
    "/var/log/nginx/production/",
    "/usr/local/lib/wasm32-wasi/",
    "org.apache.lucene.index.codecs."
  ]
  const modules = [
    "OccupiedEntry::",
    "VacantEntry::",
    "BlockPostingsWriter::",
    "SegmentReader::",
    "access_shard_",
    "simd_vector_lane_"
  ]
  const actions = [
    "insert_or_assign",
    "get_unchecked_mut",
    "advance_skip_block",
    "decode_compressed_tail",
    "flush_checkpoint_v2",
    "lookup_by_prefix_id"
  ]

  var rng = 0xBADC0FFE'u32
  result = newSeqOfCap[string](720)
  for i in 0 ..< 720:
    let ns = namespaces[i mod namespaces.len]
    let m = modules[(i div 6) mod modules.len]
    let a = actions[(i div 36) mod actions.len]
    let shard = i div 216
    var s = ns & m & a & "_" & $shard & "_" & $(i mod 41)
    if (i and 3) == 0:
      # Also add shorter prefix entry to exercise intermediate terminal nodes
      result.add(ns & m & a)
    elif (i and 1) == 0:
      let rv = xorshift32(rng)
      s.add("." & char(ord('a') + int(rv mod 26'u32)) & char(ord('a') + int((rv shr 5) mod 26'u32)))
    result.add(s)

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()

  let dict = buildDictionary()
  let trie = buildMarisaTrie(dict)

  var h = 14695981039346656037'u64
  h = fnv64(h, uint64(trie.layers.len))
  for layer in trie.layers:
    h = fnv64(h, uint64(layer.numNodes))
    h = fnv64(h, uint64(layer.numTerminals))
    h = fnv64(h, uint64(layer.louds.numBits))
  h = fnv64(h, uint64(trie.flatTails.len))

  let nTerms = trie.layers[0].numTerminals

  # 1. Bidirectional round-trip: reverseLookup(keyId) -> lookup(str) == keyId
  for keyId in 0'u32 ..< nTerms:
    let s = reverseLookup(trie, keyId)
    let gotId = lookup(trie, s)
    if gotId != int32(keyId):
      return 0xDEAD0001'u64 or uint64(keyId)
    h = fnv64(h, uint64(gotId))
    h = fnv64(h, uint64(s.len))

  # 2. Negative lookup checks
  for i in 0 ..< dict.len:
    if (i and 7) == 0:
      var bad = dict[i] & "~missing"
      if lookup(trie, bad) != -1'i32:
        return 0xDEAD0002'u64 or uint64(i)

  # 3. Common prefix search on full keys
  for i in 0 ..< 120:
    let q = dict[(i * 7) mod dict.len] & "/extra_suffix"
    let matches = commonPrefixSearch(trie, q)
    if matches.len == 0:
      return 0xDEAD0003'u64 or uint64(i)
    for m in matches:
      h = fnv64(h, uint64(m.keyId))
      h = fnv64(h, uint64(m.len))

  # 4. Predictive prefix search on namespace + module prefixes
  const prefixes = [
    "std::collections::hash_map::OccupiedEntry::",
    "std::collections::btree_map::SegmentReader::",
    "/var/log/nginx/production/access_shard_",
    "/usr/local/lib/wasm32-wasi/simd_vector_lane_",
    "org.apache.lucene.index.codecs.BlockPostingsWriter::",
    "std::sync::atomic::Ordering::"
  ]
  for p in prefixes:
    let ids = predictiveSearch(trie, p)
    h = fnv64(h, uint64(ids.len))
    for id in ids:
      h = fnv64(h, uint64(id))

  result = h
