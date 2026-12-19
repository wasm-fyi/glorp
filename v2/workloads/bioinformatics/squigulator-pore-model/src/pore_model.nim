const KMER_LEN* = 5
const NUM_KMERS* = 1024

type
  PoreKmer* = object
    levelMean*: float32
    levelStd*: float32
    dwellMean*: float32

  PoreModel* = array[NUM_KMERS, PoreKmer]

proc splitmix64*(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  result = z xor (z shr 31)

proc buildPoreModel*(): PoreModel =
  # Biophysical base contributions across the 5-mer pore constriction (A=0, C=1, G=2, T=3)
  const posBaseLvl: array[5, array[4, float32]] = [
    [-2.4'f32, 3.1'f32, -1.2'f32, 0.9'f32],
    [-6.5'f32, 8.2'f32, -3.7'f32, 2.5'f32],
    [-14.8'f32, 16.4'f32, -8.5'f32, 7.1'f32],
    [-7.9'f32, 9.1'f32, -4.4'f32, 3.6'f32],
    [-2.1'f32, 2.7'f32, -1.0'f32, 0.7'f32],
  ]
  const baseNoise: array[4, float32] = [1.4'f32, 2.1'f32, 1.8'f32, 1.6'f32]
  const baseDwell: array[4, float32] = [8.0'f32, 9.5'f32, 11.2'f32, 8.6'f32]

  for idx in 0 ..< NUM_KMERS:
    let b0 = (idx shr 8) and 3
    let b1 = (idx shr 6) and 3
    let b2 = (idx shr 4) and 3
    let b3 = (idx shr 2) and 3
    let b4 = idx and 3

    var lvl = 92.5'f32 +
      posBaseLvl[0][b0] + posBaseLvl[1][b1] +
      posBaseLvl[2][b2] + posBaseLvl[3][b3] + posBaseLvl[4][b4]

    # Dinucleotide stacking interaction around central triplet
    if b1 == b2: lvl += 2.6'f32
    if b2 == b3: lvl -= 1.9'f32
    if b1 == 2 and b2 == 1: lvl += 3.4'f32 # CpG/GpC-like shift

    var stdv = 0.95'f32 + 0.45'f32 * baseNoise[b2] + 0.25'f32 * baseNoise[b1]
    if b1 == b2 and b2 == b3:
      stdv *= 0.85'f32

    var dwell = baseDwell[b2]
    if b1 == b2 and b2 == b3:
      dwell += 3.8'f32 # homopolymer motor stall

    result[idx] = PoreKmer(levelMean: lvl, levelStd: stdv, dwellMean: dwell)

proc encodeKmer*(bases: openArray[uint8]; offset: int): int {.inline.} =
  ((int(bases[offset]) shl 8) or
   (int(bases[offset + 1]) shl 6) or
   (int(bases[offset + 2]) shl 4) or
   (int(bases[offset + 3]) shl 2) or
   int(bases[offset + 4]))

proc synthDna*(rng: var uint64; length: int): seq[uint8] =
  result = newSeq[uint8](length)
  var i = 0
  while i < length:
    let r = splitmix64(rng)
    # Periodic homopolymer tract for realistic translocation dwell variation
    if (r and 63'u64) == 0'u64 and i + 5 <= length:
      let b = uint8((r shr 6) and 3'u64)
      for k in 0 ..< 5:
        result[i + k] = b
      i += 5
    else:
      result[i] = uint8((r shr 2) and 3'u64)
      i += 1

proc mutateDna*(rng: var uint64; src: openArray[uint8]; snpRatePermille, indelRatePermille: int): seq[uint8] =
  result = newSeqOfCap[uint8](src.len + 16)
  var i = 0
  while i < src.len:
    let r = int(splitmix64(rng) mod 1000'u64)
    if r < indelRatePermille:
      if (r and 1) == 0:
        # 1-bp deletion
        i += 1
        continue
      else:
        # 1-bp insertion
        result.add(uint8(splitmix64(rng) and 3'u64))
    elif r < indelRatePermille + snpRatePermille:
      let alt = (src[i] + 1'u8 + uint8(splitmix64(rng) mod 3'u64)) and 3'u8
      result.add(alt)
      i += 1
      continue
    result.add(src[i])
    i += 1
