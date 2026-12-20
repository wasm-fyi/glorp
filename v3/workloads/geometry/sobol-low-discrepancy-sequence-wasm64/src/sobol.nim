{.push checks: off.}

const
  MaxSobolDims* = 16
  SobolBits* = 32
  Inv2Pow32* = 2.3283064365386962890625e-10'f64 # exact 2^-32

type
  PolySpec* = object
    deg*: int32
    a*: uint32
    m*: array[6, uint32]

  SobolCtx* = object
    dims*: int32
    index*: uint32
    x*: array[MaxSobolDims, uint32]
    v*: array[MaxSobolDims, array[SobolBits, uint32]]

# Joe & Kuo (2008) primitive polynomials & initial direction numbers for dims 2..16
# Dimension 0 is the standard base-2 van der Corput sequence (v[i] = 1 << (31 - i)).
const JoeKuoSpecs*: array[MaxSobolDims - 1, PolySpec] = [
  PolySpec(deg: 1, a: 0'u32, m: [1'u32, 0, 0, 0, 0, 0]),          # dim 2: s=1, a=0
  PolySpec(deg: 2, a: 1'u32, m: [1'u32, 3, 0, 0, 0, 0]),          # dim 3: s=2, a=1
  PolySpec(deg: 3, a: 1'u32, m: [1'u32, 3, 1, 0, 0, 0]),          # dim 4: s=3, a=1
  PolySpec(deg: 3, a: 2'u32, m: [1'u32, 1, 1, 0, 0, 0]),          # dim 5: s=3, a=2
  PolySpec(deg: 4, a: 1'u32, m: [1'u32, 1, 3, 3, 0, 0]),          # dim 6: s=4, a=1
  PolySpec(deg: 4, a: 4'u32, m: [1'u32, 3, 5, 13, 0, 0]),         # dim 7: s=4, a=4
  PolySpec(deg: 5, a: 2'u32, m: [1'u32, 1, 5, 5, 17, 0]),         # dim 8: s=5, a=2
  PolySpec(deg: 5, a: 4'u32, m: [1'u32, 1, 5, 5, 5, 0]),          # dim 9: s=5, a=4
  PolySpec(deg: 5, a: 7'u32, m: [1'u32, 1, 7, 11, 19, 0]),        # dim 10: s=5, a=7
  PolySpec(deg: 5, a: 11'u32, m: [1'u32, 1, 5, 1, 1, 0]),         # dim 11: s=5, a=11
  PolySpec(deg: 5, a: 13'u32, m: [1'u32, 1, 1, 3, 7, 0]),         # dim 12: s=5, a=13
  PolySpec(deg: 5, a: 14'u32, m: [1'u32, 3, 3, 9, 9, 0]),         # dim 13: s=5, a=14
  PolySpec(deg: 6, a: 1'u32, m: [1'u32, 3, 7, 13, 3, 49]),        # dim 14: s=6, a=1
  PolySpec(deg: 6, a: 13'u32, m: [1'u32, 1, 5, 11, 27, 33]),      # dim 15: s=6, a=13
  PolySpec(deg: 6, a: 16'u32, m: [1'u32, 1, 1, 5, 19, 61])        # dim 16: s=6, a=16
]

proc ctz32*(x: uint32): int32 {.inline.} =
  ## Count trailing zeros of a non-zero 32-bit unsigned integer.
  const DeBruijn32: array[32, int32] = [
    0'i32, 1, 28, 2, 29, 14, 24, 3,
    30, 22, 20, 15, 25, 17, 4, 8,
    31, 27, 13, 23, 21, 19, 16, 7,
    26, 12, 18, 6, 11, 5, 10, 9
  ]
  let lsb = x and (0'u32 - x)
  DeBruijn32[(lsb * 0x077CB531'u32) shr 27]

proc initSobol*(ctx: var SobolCtx, dims: int32) =
  ctx.dims = if dims > MaxSobolDims: MaxSobolDims else: dims
  ctx.index = 0'u32
  for d in 0 ..< MaxSobolDims:
    ctx.x[d] = 0'u32

  # Dimension 0: standard van der Corput direction numbers
  for i in 0 ..< SobolBits:
    ctx.v[0][i] = 1'u32 shl (31 - i)

  # Dimensions 1 .. dims-1: Joe & Kuo recurrence
  for d in 1 ..< ctx.dims:
    let spec = JoeKuoSpecs[d - 1]
    let s = spec.deg
    for i in 0 ..< s:
      ctx.v[d][i] = spec.m[i] shl (31 - i)
    for i in s ..< SobolBits:
      var val = ctx.v[d][i - s] xor (ctx.v[d][i - s] shr uint32(s))
      for k in 1 ..< s:
        if ((spec.a shr uint32(s - 1 - k)) and 1'u32) != 0'u32:
          val = val xor ctx.v[d][i - k]
      ctx.v[d][i] = val

proc resetSobol*(ctx: var SobolCtx) {.inline.} =
  ctx.index = 0'u32
  for d in 0 ..< ctx.dims:
    ctx.x[d] = 0'u32

proc nextSobolRaw*(ctx: var SobolCtx) {.inline.} =
  ## Advance Sobol state using Antonov-Saleev Gray-code incremental XOR.
  ## Call after reading index 0 (initial all-zero point) to advance to index+1.
  let nextIdx = ctx.index + 1'u32
  let c = ctz32(nextIdx)
  for d in 0 ..< ctx.dims:
    ctx.x[d] = ctx.x[d] xor ctx.v[d][c]
  ctx.index = nextIdx

proc directSobolRaw*(ctx: SobolCtx, index: uint32, outRaw: var array[MaxSobolDims, uint32]) =
  ## Compute Gray-code Sobol point at arbitrary index directly without sequential state.
  let gray = index xor (index shr 1)
  for d in 0 ..< ctx.dims:
    var acc = 0'u32
    var g = gray
    var bit = 0
    while g != 0'u32:
      if (g and 1'u32) != 0'u32:
        acc = acc xor ctx.v[d][bit]
      g = g shr 1
      inc bit
    outRaw[d] = acc
