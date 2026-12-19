{.push checks: off.}

const
  DB_N* = 2048
  QUERY_N* = 192
  DIM* = 64
  NUM_CLASSES* = 8
  MODES_PER_CLASS* = 2
  NUM_MODES* = NUM_CLASSES * MODES_PER_CLASS # 16 semantic modes

  IVF_K* = 32
  PQ_M* = 8
  PQ_DSUB* = 8
  PQ_KSUB* = 32
  TOP_K* = 11

type
  EmbeddingDataset* = object
    dbVecs*: seq[float32]
    dbLabels*: seq[int32]
    queryVecs*: seq[float32]
    queryLabels*: seq[int32]

proc splitmix64*(s_in: uint64): uint64 {.inline.} =
  var s = s_in + 0x9e3779b97f4a7c15'u64
  s = (s xor (s shr 30)) * 0xbf58476d1ce4e5b9'u64
  s = (s xor (s shr 27)) * 0x94d049bb133111eb'u64
  s xor (s shr 31)

proc randNormalApprox(rng: var uint64): float32 {.inline.} =
  # Irwin-Hall sum of 4 uniforms minus 2.0 (zero mean, std ~ 0.577)
  var acc = 0.0'f32
  for _ in 0 ..< 4:
    rng = splitmix64(rng)
    acc += float32(rng and 0xFFFF'u64) / 65536.0'f32
  acc - 2.0'f32

proc buildEmbeddingDataset*(seed: uint64): EmbeddingDataset =
  var rng = seed
  var modes = newSeq[float32](NUM_MODES * DIM)
  for m in 0 ..< NUM_MODES:
    let cls = m div MODES_PER_CLASS
    for d in 0 ..< DIM:
      rng = splitmix64(rng)
      let base = float32(rng and 0xFFFF'u64) / 65536.0'f32 * 2.0'f32 - 1.0'f32
      # Class-selective subspace boost so classes occupy distinct regions in R^64
      let boost = if (d div 8) == cls: 1.55'f32 else: 0.0'f32
      modes[m * DIM + d] = base * 0.85'f32 + boost

  var ds: EmbeddingDataset
  ds.dbVecs = newSeq[float32](DB_N * DIM)
  ds.dbLabels = newSeq[int32](DB_N)
  ds.queryVecs = newSeq[float32](QUERY_N * DIM)
  ds.queryLabels = newSeq[int32](QUERY_N)

  for i in 0 ..< DB_N:
    let mode = i mod NUM_MODES
    let cls = int32(mode div MODES_PER_CLASS)
    ds.dbLabels[i] = cls
    for d in 0 ..< DIM:
      ds.dbVecs[i * DIM + d] = modes[mode * DIM + d] + randNormalApprox(rng) * 0.34'f32

  for q in 0 ..< QUERY_N:
    rng = splitmix64(rng)
    let mode = int(rng mod uint64(NUM_MODES))
    let cls = int32(mode div MODES_PER_CLASS)
    ds.queryLabels[q] = cls
    for d in 0 ..< DIM:
      ds.queryVecs[q * DIM + d] = modes[mode * DIM + d] + randNormalApprox(rng) * 0.36'f32

  ds
