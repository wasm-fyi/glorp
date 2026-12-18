{.push checks: off.}

import segtree

proc glorp_heap_reset() {.importc: "glorp_heap_reset", header: "glorp_shim.h".}

var
  g_tree: SegTree
  g_init: array[MAX_N, int64]
  g_ref: array[MAX_N, int64]

proc fnv64(hIn: uint64; v: uint64): uint64 {.inline.} =
  (hIn xor v) * 1099511628211'u64

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc refApply(l, r: int; mul, add: int64) =
  for i in l .. r:
    g_ref[i] = mul * g_ref[i] + add

proc refQuery(l, r: int): QueryRes =
  var s = 0'i64
  var mn = INF_VAL
  var mx = -INF_VAL
  for i in l .. r:
    let v = g_ref[i]
    s += v
    if v < mn: mn = v
    if v > mx: mx = v
  QueryRes(sumVal: s, minVal: mn, maxVal: mx)

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()

  var h = 14695981039346656037'u64
  var rng = 0x517cc1b727220a95'u64

  for pass in 0 ..< 4:
    let n = 256 + pass * 256
    for i in 0 ..< n:
      let z = splitmix64(rng)
      let v = int64(z mod 2001'u64) - 1000'i64
      g_init[i] = v
      g_ref[i] = v

    g_tree.build(g_init.toOpenArray(0, n - 1))

    # Track per-pass affine ops using ARC-managed seq to exercise --mm:arc cleanly
    var checksumBatch = newSeq[int64](0)
    var scaleCount = 0

    let numOps = 600 + pass * 200
    for step in 0 ..< numOps:
      let z1 = splitmix64(rng)
      let z2 = splitmix64(rng)
      var l = int(z1 mod uint64(n))
      var r = int(z2 mod uint64(n))
      if l > r:
        let tmp = l
        l = r
        r = tmp

      let opKind = step mod 5
      if opKind == 0 or opKind == 1 or opKind == 2:
        # Affine transform: alternate assign (mul=0), add (mul=1), negate (mul=-1), and bounded scale (mul=2)
        var mul: int64
        var add: int64
        let mode = int((z1 shr 20) mod 6'u64)
        if mode == 0:
          mul = 0'i64
          add = int64((z2 shr 16) mod 1001'u64) - 500'i64
        elif mode == 1 or mode == 2 or scaleCount >= 14:
          mul = 1'i64
          add = int64((z2 shr 16) mod 401'u64) - 200'i64
        elif mode == 3:
          mul = -1'i64
          add = int64((z2 shr 16) mod 201'u64) - 100'i64
        else:
          mul = if (z1 and 1'u64) == 0'u64: 2'i64 else: -2'i64
          add = int64((z2 shr 16) mod 101'u64) - 50'i64
          scaleCount += 1

        g_tree.rangeAffine(l, r, mul, add)
        if pass <= 1:
          refApply(l, r, mul, add)
      else:
        let qr = g_tree.rangeQuery(l, r)
        if pass <= 1:
          let exp = refQuery(l, r)
          if qr.sumVal != exp.sumVal or qr.minVal != exp.minVal or qr.maxVal != exp.maxVal:
            return 0xDEAD0001'u64
        checksumBatch.add(qr.sumVal xor qr.minVal xor qr.maxVal)
        h = fnv64(h, cast[uint64](qr.sumVal))
        h = fnv64(h, cast[uint64](qr.minVal))
        h = fnv64(h, cast[uint64](qr.maxVal))

    for v in checksumBatch:
      h = fnv64(h, cast[uint64](v))

    # Full-range final check across entire tree
    let fullRes = g_tree.rangeQuery(0, n - 1)
    if pass <= 1:
      let expFull = refQuery(0, n - 1)
      if fullRes.sumVal != expFull.sumVal or fullRes.minVal != expFull.minVal or fullRes.maxVal != expFull.maxVal:
        return 0xDEAD0002'u64
    h = fnv64(h, cast[uint64](fullRes.sumVal))
    h = fnv64(h, cast[uint64](fullRes.minVal))
    h = fnv64(h, cast[uint64](fullRes.maxVal))

  h
