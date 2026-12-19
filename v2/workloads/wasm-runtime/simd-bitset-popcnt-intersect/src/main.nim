{.push checks: off.}

import roaring

proc glorp_heap_reset() {.importc.}

proc mix64(x_in: uint64): uint64 {.inline.} =
  var x = x_in + 0x9e3779b97f4a7c15'u64
  x = (x xor (x shr 30)) * 0xbf58476d1ce4e5b9'u64
  x = (x xor (x shr 27)) * 0x94d049bb133111eb'u64
  return x xor (x shr 31)

proc fnv64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc scalarPopcnt(bits: openArray[uint8]): uint32 =
  for b in bits:
    var x = b
    while x != 0:
      x = x and (x - 1'u8)
      inc result

proc buildSyntheticBitmap(seed: uint64, numContainers: int): RoaringBitmap =
  result = RoaringBitmap(containers: @[])
  var rng = seed
  for idx in 0 ..< numContainers:
    let key = uint16(idx * 3 + (if (idx and 1) == 0: 0 else: 1))
    # Mix dense bitset containers (even idx) and sparse sorted array containers (odd idx)
    if (idx mod 3) != 2:
      var c = makeBitsetContainer(key)
      # Fill dense cluster + pseudo-random bits
      for w in 0 ..< (CHUNK_BYTES div 8):
        rng = mix64(rng)
        var word = rng
        if (idx and 1) == 0:
          word = word or (mix64(rng xor 0xa5a5a5a5'u64) and 0x55AA33CC55AA33CC'u64)
        let base = w * 8
        for k in 0 ..< 8:
          c.bits[base + k] = uint8((word shr (k * 8)) and 0xFF'u64)
      c.refreshCardinality()
      result.containers.add(c)
    else:
      var c = makeArrayContainer(key)
      var pos = 0'u32
      while pos < 65000'u32 and c.vals.len < 1600:
        rng = mix64(rng)
        pos += uint32(1'u64 + (rng and 63'u64))
        if pos < 65536'u32:
          c.vals.add(uint16(pos))
      c.card = uint32(c.vals.len)
      result.containers.add(c)

proc runWorkload(): uint64 =
  let bmA = buildSyntheticBitmap(0x524F4152494E4731'u64, 10)
  let bmB = buildSyntheticBitmap(0x524F4152494E4732'u64, 10)
  let bmC = buildSyntheticBitmap(0x524F4152494E4733'u64, 10)

  # Self-check SIMD popcnt + extadd_pairwise against scalar popcnt on first dense container
  if bmA.containers[0].kind == ckBitset:
    let sc = scalarPopcnt(bmA.containers[0].bits)
    if sc != bmA.containers[0].card:
      return 0xdead0001'u64

  let abInter = intersectBitmaps(bmA, bmB)
  let abcInter = intersectBitmaps(abInter, bmC)
  let abUnion = unionBitmaps(bmA, bmB)

  var h = 14695981039346656037'u64
  for c in abcInter.containers:
    h = fnv64(h, uint64(c.key))
    h = fnv64(h, uint64(c.card))
    if c.kind == ckBitset:
      for i in countup(0, CHUNK_BYTES - 1, 64):
        h = fnv64(h, uint64(c.bits[i]))
    else:
      for v in c.vals:
        h = fnv64(h, uint64(v))

  for c in abUnion.containers:
    h = fnv64(h, uint64(c.key))
    h = fnv64(h, uint64(c.card))

  # Symmetric difference and set difference Hamming weights across matching keys
  var i = 0
  var j = 0
  while i < bmA.containers.len and j < bmB.containers.len:
    let ka = bmA.containers[i].key
    let kb = bmB.containers[j].key
    if ka == kb:
      let xw = xorCardContainers(bmA.containers[i], bmB.containers[j])
      let anw = andNotCardContainers(bmA.containers[i], bmB.containers[j])
      h = fnv64(h, uint64(xw) xor (uint64(anw) shl 32))
      inc i
      inc j
    elif ka < kb:
      inc i
    else:
      inc j

  return mix64(h)

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  return runWorkload()
