import types
import myers
import corpus

proc glorp_heap_reset() {.importc.}

proc fnv1a64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc runDiffSuite(): uint64 =
  var h = 14695981039346656037'u64

  let specs = [
    (1, 28, 0xD1FF_0001'u64),
    (2, 36, 0xD1FF_0002'u64),
    (3, 44, 0xD1FF_0003'u64),
    (4, 52, 0xD1FF_0004'u64),
  ]

  for idx in 0 ..< specs.len:
    let (pid, nFuncs, seed) = specs[idx]
    var (docA, docB) = buildSourcePair(pid, nFuncs, seed)

    let (opsFwd, stFwd) = diffPatienceMyers(docA, docB)
    if not verifyEditScript(docA, docB, opsFwd):
      return 0xDEAD_0000_0000_0000'u64 or uint64(pid)

    let (opsRev, stRev) = diffPatienceMyers(docB, docA)
    if not verifyEditScript(docB, docA, opsRev):
      return 0xDEAD_0001_0000_0000'u64 or uint64(pid)

    h = fnv1a64(h, uint64(pid))
    h = fnv1a64(h, uint64(stFwd.anchorsFound))
    h = fnv1a64(h, uint64(stFwd.keeps))
    h = fnv1a64(h, uint64(stFwd.deletes))
    h = fnv1a64(h, uint64(stFwd.inserts))
    h = fnv1a64(h, uint64(stFwd.hunks))
    h = fnv1a64(h, uint64(stRev.keeps))
    h = fnv1a64(h, uint64(stRev.deletes))
    h = fnv1a64(h, uint64(stRev.inserts))

    for oi in 0 ..< opsFwd.len:
      let op = opsFwd[oi]
      let code = (uint64(ord(op.kind)) shl 32) or (uint64(op.aIdx) shl 16) or uint64(op.bIdx)
      h = fnv1a64(h, code)
  h

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()
  runDiffSuite()
