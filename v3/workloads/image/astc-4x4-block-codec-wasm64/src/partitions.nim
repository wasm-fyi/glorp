## ASTC 1024-Partition Seed Table & Khronos hash52 Partition Generator
## Implements exact ASTC specification Section C.2.21 partition assignment,
## precomputes canonical deduplicated 2-partition masks across all 1024 seeds,
## and ranks top partition candidates for a 4x4 RGBA block via intra-partition SSE.

const
  NUM_PARTITION_SEEDS* = 1024
  MAX_UNIQUE_PART2* = 1024

type
  BlockTexels* = array[16, array[4, uint8]]

  PartitionTable4x4* = object
    mask2*: array[NUM_PARTITION_SEEDS, uint16]    # bit i = partition (0 or 1) of texel i
    pop1*: array[NUM_PARTITION_SEEDS, uint8]      # count of texels in partition 1
    uniqueSeeds*: array[MAX_UNIQUE_PART2, uint16] # representative seed for each unique non-trivial mask
    uniqueCount*: int

proc hash52*(pIn: uint32): uint32 {.inline.} =
  ## Exact Khronos ASTC spec hash52(p) polynomial/xorshift mixer.
  var p = pIn
  p = p xor (p shr 15)
  p = p * 0xEEDE0891'u32
  p = p xor (p shr 5)
  p = p + (p shl 16)
  p = p xor (p shr 7)
  p = p xor (p shr 3)
  p = p xor (p shl 6)
  p = p xor (p shr 17)
  p

proc selectPartition4x4*(seedIn: int, xIn, yIn: int, partitionCount: int): int {.inline.} =
  ## Exact ASTC spec partition assignment for small 4x4 block (small_block = true -> x<<=1, y<<=1).
  if partitionCount <= 1:
    return 0
  let x = xIn shl 1
  let y = yIn shl 1
  var seed = uint32(seedIn)
  seed += uint32(partitionCount - 1) * 1024'u32
  let rnum = hash52(seed)

  var seed1 = int(rnum and 0xF'u32)
  var seed2 = int((rnum shr 4) and 0xF'u32)
  var seed3 = int((rnum shr 8) and 0xF'u32)
  var seed4 = int((rnum shr 12) and 0xF'u32)
  var seed5 = int((rnum shr 16) and 0xF'u32)
  var seed6 = int((rnum shr 20) and 0xF'u32)

  seed1 = seed1 * seed1
  seed2 = seed2 * seed2
  seed3 = seed3 * seed3
  seed4 = seed4 * seed4
  seed5 = seed5 * seed5
  seed6 = seed6 * seed6

  var sh1, sh2: int
  if (seed and 1'u32) != 0'u32:
    sh1 = if (seed and 2'u32) != 0'u32: 4 else: 5
    sh2 = if partitionCount == 3: 6 else: 5
  else:
    sh1 = if partitionCount == 3: 6 else: 5
    sh2 = if (seed and 2'u32) != 0'u32: 4 else: 5

  seed1 = seed1 shr sh1
  seed2 = seed2 shr sh2
  seed3 = seed3 shr sh1
  seed4 = seed4 shr sh2
  seed5 = seed5 shr sh1
  seed6 = seed6 shr sh2

  var a = seed1 * x + seed2 * y + int(rnum shr 14)
  var b = seed3 * x + seed4 * y + int(rnum shr 10)
  var c = seed5 * x + seed6 * y + int(rnum shr 6)

  a = a and 0x3F
  b = b and 0x3F
  c = c and 0x3F

  if partitionCount <= 2:
    c = 0

  if a >= b and a >= c: return 0
  elif b >= c: return 1
  else: return 2

proc buildPartitionTable*(tbl: var PartitionTable4x4) =
  ## Precompute all 1024 2-partition masks and deduplicate equivalent masks (including complement symmetry).
  var seen: array[65536 div 32, uint32]
  for i in 0 ..< seen.len:
    seen[i] = 0'u32
  tbl.uniqueCount = 0

  for seed in 0 ..< NUM_PARTITION_SEEDS:
    var mask = 0'u16
    var pop = 0'u8
    for y in 0 ..< 4:
      for x in 0 ..< 4:
        let p = selectPartition4x4(seed, x, y, 2)
        if p != 0:
          mask = mask or uint16(1 shl (y * 4 + x))
          inc pop
    tbl.mask2[seed] = mask
    tbl.pop1[seed] = pop

    # Canonicalize mask so bit 0 is always 0 (swapping part 0 & part 1 yields same partition)
    if pop >= 2'u8 and pop <= 14'u8:
      let canon = if (mask and 1'u16) != 0'u16: (not mask) and 0xFFFF'u16 else: mask
      let wordIdx = int(canon) shr 5
      let bitMask = 1'u32 shl (int(canon) and 31)
      if (seen[wordIdx] and bitMask) == 0'u32:
        seen[wordIdx] = seen[wordIdx] or bitMask
        tbl.uniqueSeeds[tbl.uniqueCount] = uint16(seed)
        inc tbl.uniqueCount

proc rankTop2Partitions*(
  tbl: PartitionTable4x4,
  texels: BlockTexels,
  topSeeds: var array[8, uint16]
): int =
  ## Fast screening over all unique seeds in the 1024-partition seed table:
  ## scores each 2-partition mask by total intra-partition RGB variance (lower = cleaner color separation),
  ## returning the top 8 best partition seeds for full endpoint + BISE weight optimization.
  var totalR = 0'i32
  var totalG = 0'i32
  var totalB = 0'i32
  var totalSq = 0'i32
  for i in 0 ..< 16:
    let r = int32(texels[i][0])
    let g = int32(texels[i][1])
    let b = int32(texels[i][2])
    totalR += r
    totalG += g
    totalB += b
    totalSq += r * r + g * g + b * b

  var bestScores: array[8, int64]
  for k in 0 ..< 8:
    bestScores[k] = 0x7FFF_FFFF_FFFF_FFFF'i64
    topSeeds[k] = 0'u16

  let nUnique = tbl.uniqueCount
  for u in 0 ..< nUnique:
    let seed = tbl.uniqueSeeds[u]
    let mask = tbl.mask2[int(seed)]
    let n1 = int32(tbl.pop1[int(seed)])
    let n0 = 16'i32 - n1

    var s1R = 0'i32
    var s1G = 0'i32
    var s1B = 0'i32
    var m = mask
    while m != 0'u16:
      # Isolate lowest set bit
      let lsb = m and uint16(-int16(m))
      var idx = 0
      var tmp = lsb
      while tmp > 1'u16:
        tmp = tmp shr 1
        inc idx
      s1R += int32(texels[idx][0])
      s1G += int32(texels[idx][1])
      s1B += int32(texels[idx][2])
      m = m xor lsb

    let s0R = totalR - s1R
    let s0G = totalG - s1G
    let s0B = totalB - s1B

    # Intra-partition SSE = totalSq - (|S0|^2 / n0 + |S1|^2 / n1)
    # Maximize (|S0|^2 * n1 + |S1|^2 * n0) / (n0 * n1) -> minimize negative!
    let sq0 = int64(s0R) * int64(s0R) + int64(s0G) * int64(s0G) + int64(s0B) * int64(s0B)
    let sq1 = int64(s1R) * int64(s1R) + int64(s1G) * int64(s1G) + int64(s1B) * int64(s1B)
    let score = int64(totalSq) * 16'i64 - ((sq0 * 16'i64) div int64(n0) + (sq1 * 16'i64) div int64(n1))

    if score < bestScores[7]:
      var pos = 7
      while pos > 0 and score < bestScores[pos - 1]:
        bestScores[pos] = bestScores[pos - 1]
        topSeeds[pos] = topSeeds[pos - 1]
        dec pos
      bestScores[pos] = score
      topSeeds[pos] = seed

  min(8, nUnique)
