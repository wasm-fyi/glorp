# Full BLS12-381 Field, Curve (G1, G2), and Optimal Ate Pairing in Montgomery Form

type
  Fp* = array[12, uint32]
  Fr* = array[8, uint32]
  Fp2* = object
    c0*, c1*: Fp
  Fp6* = object
    c0*, c1*, c2*: Fp2
  Fp12* = object
    c0*, c1*: Fp6
  G1Point* = object
    x*, y*, z*: Fp
  G2Point* = object
    x*, y*, z*: Fp2

const FP_P*: Fp = [0xffffaaab'u32, 0xb9feffff'u32, 0xb153ffff'u32, 0x1eabfffe'u32, 0xf6b0f624'u32, 0x6730d2a0'u32, 0xf38512bf'u32, 0x64774b84'u32, 0x434bacd7'u32, 0x4b1ba7b6'u32, 0x397fe69a'u32, 0x1a0111ea'u32]
const FP_ONE*: Fp = [0x0002fffd'u32, 0x76090000'u32, 0xc40c0002'u32, 0xebf4000b'u32, 0x53c758ba'u32, 0x5f489857'u32, 0x70525745'u32, 0x77ce5853'u32, 0xa256ec6d'u32, 0x5c071a97'u32, 0xfa80e493'u32, 0x15f65ec3'u32]
const FP_R2*: Fp = [0x1c341746'u32, 0xf4df1f34'u32, 0x09d104f1'u32, 0x0a76e6a6'u32, 0x4c95b6d5'u32, 0x8de5476c'u32, 0x939d83c0'u32, 0x67eb88a9'u32, 0xb519952d'u32, 0x9a793e85'u32, 0x92cae3aa'u32, 0x11988fe5'u32]
const FP_INV*: uint32 = 0xfffcfffd'u32
const FP_ZERO*: Fp = [0'u32, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
const FP_FOUR_MONT*: Fp = [0x000cfff3'u32, 0xaa270000'u32, 0xfc34000a'u32, 0x53cc0032'u32, 0x6b0a807f'u32, 0x478fe97a'u32, 0xe6ba24d7'u32, 0xb1d37ebe'u32, 0xbf78ab2f'u32, 0x8ec9733b'u32, 0x3d83de7e'u32, 0x09d64551'u32]

const FR_MOD*: Fr = [0x00000001'u32, 0xffffffff'u32, 0xfffe5bfe'u32, 0x53bda402'u32, 0x09a1d805'u32, 0x3339d808'u32, 0x299d7d48'u32, 0x73eda753'u32]
const FR_ONE*: Fr = [0xfffffffe'u32, 0x00000001'u32, 0x00034802'u32, 0x5884b7fa'u32, 0xecbc4ff5'u32, 0x998c4fef'u32, 0xacc5056f'u32, 0x1824b159'u32]
const FR_R2*: Fr = [0xf3f29c6d'u32, 0xc999e990'u32, 0x87925c23'u32, 0x2b6cedcb'u32, 0x7254398f'u32, 0x05d31496'u32, 0x9f59ff11'u32, 0x0748d9d9'u32]
const FR_INV*: uint32 = 0xffffffff'u32
const FR_ZERO*: Fr = [0'u32, 0, 0, 0, 0, 0, 0, 0]

const G1_X_MONT*: Fp = [0xfd530c16'u32, 0x5cb38790'u32, 0x9976fff5'u32, 0x7817fc67'u32, 0x143ba1c1'u32, 0x154f95c7'u32, 0xf3d0e747'u32, 0xf0ae6acd'u32, 0x21dbf440'u32, 0xedce6ecc'u32, 0x9e0bfb75'u32, 0x12017741'u32]
const G1_Y_MONT*: Fp = [0x0ce72271'u32, 0xbaac93d5'u32, 0x7918fd8e'u32, 0x8c22631a'u32, 0x570725ce'u32, 0xdd595f13'u32, 0x50405194'u32, 0x51ac5829'u32, 0xad0059c0'u32, 0x0e1c8c3f'u32, 0x5008a26a'u32, 0x0bbc3efc'u32]
const G2_X0_MONT*: Fp = [0x02940a10'u32, 0xf5f28fa2'u32, 0x87b4961a'u32, 0xb3f5fb26'u32, 0x3e2ae580'u32, 0xa1a893b5'u32, 0x1a3caee9'u32, 0x9894999d'u32, 0x1863366b'u32, 0x6f67b763'u32, 0x4350bcd7'u32, 0x05819192'u32]
const G2_X1_MONT*: Fp = [0x9e23f606'u32, 0xa5a9c075'u32, 0xbccd60c3'u32, 0xaaa0c59d'u32, 0xe2867806'u32, 0x3bb17e18'u32, 0x8541b367'u32, 0x1b1ab6cc'u32, 0xf2158547'u32, 0xc2b6ed0e'u32, 0x7360edf3'u32, 0x11922a09'u32]
const G2_Y0_MONT*: Fp = [0x60494c4a'u32, 0x4c730af8'u32, 0x5e369c5a'u32, 0x597cfa1f'u32, 0xaa0a635a'u32, 0xe7e6856c'u32, 0x6e0d495f'u32, 0xbbefb5e9'u32, 0xf0ef25a2'u32, 0x07d3a975'u32, 0x7e80dae5'u32, 0x0083fd8e'u32]
const G2_Y1_MONT*: Fp = [0xdf64b05d'u32, 0xadc0fc92'u32, 0x2b1461dc'u32, 0x18aa270a'u32, 0x3be4eba0'u32, 0x86adac6a'u32, 0xc93da33a'u32, 0x79495c4e'u32, 0xa43ccaed'u32, 0xe7175850'u32, 0x63de1bf2'u32, 0x0b2bc2a1'u32]

const GAMMA1_X*: array[5, Fp] = [
  [0xb319d465'u32, 0x07089552'u32, 0xb50a8313'u32, 0xc6695f92'u32, 0xd117228f'u32, 0x97e83ccc'u32, 0xb2dc29ee'u32, 0xa35baeca'u32, 0x5daace4d'u32, 0x1ce393ea'u32, 0xb0fb66eb'u32, 0x08f2220f'u32],
  [0x00000000'u32, 0x00000000'u32, 0x00000000'u32, 0x00000000'u32, 0x00000000'u32, 0x00000000'u32, 0x00000000'u32, 0x00000000'u32, 0x00000000'u32, 0x00000000'u32, 0x00000000'u32, 0x00000000'u32],
  [0x5aa30fda'u32, 0x7bcfa7a2'u32, 0x2a927e7c'u32, 0xdc17dec1'u32, 0x6b4ebef1'u32, 0x2f088dd8'u32, 0xda74d4a7'u32, 0xd1ca2087'u32, 0x96cebc1d'u32, 0x2da25966'u32, 0xbbfd87d2'u32, 0x0e2b7eed'u32],
  [0x867545c3'u32, 0x890dc9e4'u32, 0x3285a5d5'u32, 0x2af32253'u32, 0x309b7e2c'u32, 0x50880866'u32, 0x7e881024'u32, 0xa20d1b8c'u32, 0xe2db9068'u32, 0x14e4f04f'u32, 0x1564853a'u32, 0x14e56d3f'u32],
  [0x0dbce43f'u32, 0x82d83cf5'u32, 0xdf9d018f'u32, 0xa2813e53'u32, 0x3c65e181'u32, 0xc6f0caa5'u32, 0x8d50fe95'u32, 0x7525cf52'u32, 0xf4798a6b'u32, 0x4a85ed50'u32, 0x6cf8eebd'u32, 0x171da0fd'u32],
]
const GAMMA1_Y*: array[5, Fp] = [
  [0x4ce5d646'u32, 0xb2f66aad'u32, 0xfc497cec'u32, 0x5842a06b'u32, 0x2599d394'u32, 0xcf4895d4'u32, 0x40a8e8d0'u32, 0xc11b9cba'u32, 0xe5a0de89'u32, 0x2e3813cb'u32, 0x88847faf'u32, 0x110eefda'u32],
  [0x8671f071'u32, 0xcd03c9e4'u32, 0x1fcda5d2'u32, 0x5dab2246'u32, 0xd3851b95'u32, 0x587042af'u32, 0x01bacb9e'u32, 0x8eb60ebe'u32, 0x83d050d2'u32, 0x03f97d6e'u32, 0x54638741'u32, 0x18f02065'u32],
  [0x5aa30fda'u32, 0x7bcfa7a2'u32, 0x2a927e7c'u32, 0xdc17dec1'u32, 0x6b4ebef1'u32, 0x2f088dd8'u32, 0xda74d4a7'u32, 0xd1ca2087'u32, 0x96cebc1d'u32, 0x2da25966'u32, 0xbbfd87d2'u32, 0x0e2b7eed'u32],
  [0x00000000'u32, 0x00000000'u32, 0x00000000'u32, 0x00000000'u32, 0x00000000'u32, 0x00000000'u32, 0x00000000'u32, 0x00000000'u32, 0x00000000'u32, 0x00000000'u32, 0x00000000'u32, 0x00000000'u32],
  [0xf242c66c'u32, 0x3726c30a'u32, 0xd1b6fe70'u32, 0x7c2ac1aa'u32, 0xba4b14a2'u32, 0xa04007fb'u32, 0x66341429'u32, 0xef517c32'u32, 0x4ed2226b'u32, 0x0095ba65'u32, 0xcc86f7dd'u32, 0x02e370ec'u32],
]
const GAMMA2_X*: array[5, Fp] = [
  [0x798dba3a'u32, 0xecfb361b'u32, 0x91865a2c'u32, 0xc100ddb8'u32, 0x232bda8e'u32, 0x0ec08ff1'u32, 0xf1ca4721'u32, 0xd5c13cc6'u32, 0xbf7b5c04'u32, 0x47222a47'u32, 0xe51c5f59'u32, 0x0110f184'u32],
  [0x798a64e8'u32, 0x30f1361b'u32, 0x7ece5a2a'u32, 0xf3b8ddab'u32, 0xc61577f7'u32, 0x16a8ca3a'u32, 0x74fd029b'u32, 0xc26a2ff8'u32, 0x60701c6e'u32, 0x3636b766'u32, 0x241b6160'u32, 0x051ba4ab'u32],
  [0xfffcaaae'u32, 0x43f5ffff'u32, 0xed47fffd'u32, 0x32b7fff2'u32, 0xa2e99d69'u32, 0x07e83a49'u32, 0x8332bb7a'u32, 0xeca8f331'u32, 0xa0f4c069'u32, 0xef148d1e'u32, 0x3eff0206'u32, 0x040ab326'u32],
  [0x8671f071'u32, 0xcd03c9e4'u32, 0x1fcda5d2'u32, 0x5dab2246'u32, 0xd3851b95'u32, 0x587042af'u32, 0x01bacb9e'u32, 0x8eb60ebe'u32, 0x83d050d2'u32, 0x03f97d6e'u32, 0x54638741'u32, 0x18f02065'u32],
  [0x867545c3'u32, 0x890dc9e4'u32, 0x3285a5d5'u32, 0x2af32253'u32, 0x309b7e2c'u32, 0x50880866'u32, 0x7e881024'u32, 0xa20d1b8c'u32, 0xe2db9068'u32, 0x14e4f04f'u32, 0x1564853a'u32, 0x14e56d3f'u32],
]

# BLS12-381 Ate parameter |x| = 0xd201000000010000 (64 bits, negative in curve param)
const BLS_X_ABS*: uint64 = 0xd201000000010000'u64

# ---------------------------------------------------------------------------
# Fp (381-bit prime field, 12 x uint32 limbs, Montgomery form)
# ---------------------------------------------------------------------------
proc fpIsZero*(a: Fp): bool =
  for i in 0 ..< 12:
    if a[i] != 0'u32: return false
  true

proc fpEq*(a, b: Fp): bool =
  for i in 0 ..< 12:
    if a[i] != b[i]: return false
  true

proc fpGeMod(a: Fp): bool =
  for i in countdown(11, 0):
    if a[i] > FP_P[i]: return true
    if a[i] < FP_P[i]: return false
  true

proc fpSubMod(a, b: Fp): Fp =
  var borrow: uint64 = 0
  for i in 0 ..< 12:
    let diff = uint64(a[i]) - uint64(b[i]) - borrow
    result[i] = uint32(diff and 0xFFFFFFFF'u64)
    borrow = (diff shr 63) and 1'u64

proc fpAdd*(a, b: Fp): Fp =
  var carry: uint64 = 0
  for i in 0 ..< 12:
    let s = uint64(a[i]) + uint64(b[i]) + carry
    result[i] = uint32(s and 0xFFFFFFFF'u64)
    carry = s shr 32
  if carry != 0'u64 or fpGeMod(result):
    result = fpSubMod(result, FP_P)

proc fpSub*(a, b: Fp): Fp =
  var borrow: uint64 = 0
  for i in 0 ..< 12:
    let diff = uint64(a[i]) - uint64(b[i]) - borrow
    result[i] = uint32(diff and 0xFFFFFFFF'u64)
    borrow = (diff shr 63) and 1'u64
  if borrow != 0'u64:
    var carry: uint64 = 0
    for i in 0 ..< 12:
      let s = uint64(result[i]) + uint64(FP_P[i]) + carry
      result[i] = uint32(s and 0xFFFFFFFF'u64)
      carry = s shr 32

proc fpNeg*(a: Fp): Fp =
  if fpIsZero(a): return a
  fpSubMod(FP_P, a)

proc fpMul*(a, b: Fp): Fp =
  var t: array[14, uint64]
  for i in 0 ..< 12:
    var c: uint64 = 0
    for j in 0 ..< 12:
      let p = t[j] + uint64(a[j]) * uint64(b[i]) + c
      t[j] = p and 0xFFFFFFFF'u64
      c = p shr 32
    let s1 = t[12] + c
    t[12] = s1 and 0xFFFFFFFF'u64
    t[13] = s1 shr 32

    let m = uint32(t[0]) * FP_INV
    let p0 = t[0] + uint64(m) * uint64(FP_P[0])
    c = p0 shr 32
    for j in 1 ..< 12:
      let p = t[j] + uint64(m) * uint64(FP_P[j]) + c
      t[j - 1] = p and 0xFFFFFFFF'u64
      c = p shr 32
    let s2 = t[12] + c
    t[11] = s2 and 0xFFFFFFFF'u64
    t[12] = t[13] + (s2 shr 32)
    t[13] = 0'u64

  for i in 0 ..< 12:
    result[i] = uint32(t[i])
  if t[12] != 0'u64 or fpGeMod(result):
    result = fpSubMod(result, FP_P)

proc fpSq*(a: Fp): Fp {.inline.} =
  fpMul(a, a)

proc fpDouble*(a: Fp): Fp {.inline.} =
  fpAdd(a, a)

proc fpPow(a: Fp, e: Fp): Fp =
  result = FP_ONE
  var base = a
  for i in 0 ..< 12:
    var w = e[i]
    for b in 0 ..< 32:
      if (w and 1'u32) != 0'u32:
        result = fpMul(result, base)
      base = fpSq(base)
      w = w shr 1

proc fpInv*(a: Fp): Fp =
  var pMinus2 = FP_P
  pMinus2[0] -= 2'u32
  fpPow(a, pMinus2)

# ---------------------------------------------------------------------------
# Fr (255-bit scalar field, 8 x uint32 limbs, Montgomery form)
# ---------------------------------------------------------------------------
proc frIsZero*(a: Fr): bool =
  for i in 0 ..< 8:
    if a[i] != 0'u32: return false
  true

proc frEq*(a, b: Fr): bool =
  for i in 0 ..< 8:
    if a[i] != b[i]: return false
  true

proc frGeMod(a: Fr): bool =
  for i in countdown(7, 0):
    if a[i] > FR_MOD[i]: return true
    if a[i] < FR_MOD[i]: return false
  true

proc frSubMod(a, b: Fr): Fr =
  var borrow: uint64 = 0
  for i in 0 ..< 8:
    let diff = uint64(a[i]) - uint64(b[i]) - borrow
    result[i] = uint32(diff and 0xFFFFFFFF'u64)
    borrow = (diff shr 63) and 1'u64

proc frAdd*(a, b: Fr): Fr =
  var carry: uint64 = 0
  for i in 0 ..< 8:
    let s = uint64(a[i]) + uint64(b[i]) + carry
    result[i] = uint32(s and 0xFFFFFFFF'u64)
    carry = s shr 32
  if carry != 0'u64 or frGeMod(result):
    result = frSubMod(result, FR_MOD)

proc frSub*(a, b: Fr): Fr =
  var borrow: uint64 = 0
  for i in 0 ..< 8:
    let diff = uint64(a[i]) - uint64(b[i]) - borrow
    result[i] = uint32(diff and 0xFFFFFFFF'u64)
    borrow = (diff shr 63) and 1'u64
  if borrow != 0'u64:
    var carry: uint64 = 0
    for i in 0 ..< 8:
      let s = uint64(result[i]) + uint64(FR_MOD[i]) + carry
      result[i] = uint32(s and 0xFFFFFFFF'u64)
      carry = s shr 32

proc frNeg*(a: Fr): Fr =
  if frIsZero(a): return a
  frSubMod(FR_MOD, a)

proc frMul*(a, b: Fr): Fr =
  var t: array[10, uint64]
  for i in 0 ..< 8:
    var c: uint64 = 0
    for j in 0 ..< 8:
      let p = t[j] + uint64(a[j]) * uint64(b[i]) + c
      t[j] = p and 0xFFFFFFFF'u64
      c = p shr 32
    let s1 = t[8] + c
    t[8] = s1 and 0xFFFFFFFF'u64
    t[9] = s1 shr 32

    let m = uint32(t[0]) * FR_INV
    let p0 = t[0] + uint64(m) * uint64(FR_MOD[0])
    c = p0 shr 32
    for j in 1 ..< 8:
      let p = t[j] + uint64(m) * uint64(FR_MOD[j]) + c
      t[j - 1] = p and 0xFFFFFFFF'u64
      c = p shr 32
    let s2 = t[8] + c
    t[7] = s2 and 0xFFFFFFFF'u64
    t[8] = t[9] + (s2 shr 32)
    t[9] = 0'u64

  for i in 0 ..< 8:
    result[i] = uint32(t[i])
  if t[8] != 0'u64 or frGeMod(result):
    result = frSubMod(result, FR_MOD)

proc frToMont*(raw: Fr): Fr =
  frMul(raw, FR_R2)

proc frFromMont*(mont: Fr): Fr =
  var oneRaw: Fr = [1'u32, 0, 0, 0, 0, 0, 0, 0]
  frMul(mont, oneRaw)

proc frFromBytes32*(bytes: array[32, uint8]): Fr =
  var raw: Fr
  for i in 0 ..< 8:
    let base = i * 4
    raw[i] = uint32(bytes[base]) or (uint32(bytes[base + 1]) shl 8) or
             (uint32(bytes[base + 2]) shl 16) or (uint32(bytes[base + 3]) shl 24)
  raw[7] = raw[7] and 0x3FFFFFFF'u32 # < 2^254 < r
  frToMont(raw)

proc frInv*(a: Fr): Fr =
  # r - 2 = FR_MOD with limb 0 decremented from 1 to 0xFFFFFFFF (borrows from limb 1)
  var exp: Fr = FR_MOD
  exp[0] = 0xFFFFFFFF'u32
  exp[1] = 0xFFFFFFFE'u32
  result = FR_ONE
  var base = a
  for i in 0 ..< 8:
    var w = exp[i]
    for b in 0 ..< 32:
      if (w and 1'u32) != 0'u32:
        result = frMul(result, base)
      base = frMul(base, base)
      w = w shr 1

# ---------------------------------------------------------------------------
# Fp2 = Fp[u] / (u^2 + 1)
# ---------------------------------------------------------------------------
proc fp2Zero*(): Fp2 {.inline.} =
  Fp2(c0: FP_ZERO, c1: FP_ZERO)

proc fp2One*(): Fp2 {.inline.} =
  Fp2(c0: FP_ONE, c1: FP_ZERO)

proc fp2Eq*(a, b: Fp2): bool {.inline.} =
  fpEq(a.c0, b.c0) and fpEq(a.c1, b.c1)

proc fp2IsZero*(a: Fp2): bool {.inline.} =
  fpIsZero(a.c0) and fpIsZero(a.c1)

proc fp2Add*(a, b: Fp2): Fp2 {.inline.} =
  Fp2(c0: fpAdd(a.c0, b.c0), c1: fpAdd(a.c1, b.c1))

proc fp2Sub*(a, b: Fp2): Fp2 {.inline.} =
  Fp2(c0: fpSub(a.c0, b.c0), c1: fpSub(a.c1, b.c1))

proc fp2Neg*(a: Fp2): Fp2 {.inline.} =
  Fp2(c0: fpNeg(a.c0), c1: fpNeg(a.c1))

proc fp2Conj*(a: Fp2): Fp2 {.inline.} =
  Fp2(c0: a.c0, c1: fpNeg(a.c1))

proc fp2Mul*(a, b: Fp2): Fp2 =
  let aa = fpMul(a.c0, b.c0)
  let bb = fpMul(a.c1, b.c1)
  let s = fpMul(fpAdd(a.c0, a.c1), fpAdd(b.c0, b.c1))
  Fp2(c0: fpSub(aa, bb), c1: fpSub(fpSub(s, aa), bb))

proc fp2Sq*(a: Fp2): Fp2 =
  let ab = fpMul(a.c0, a.c1)
  let c0 = fpMul(fpAdd(a.c0, a.c1), fpSub(a.c0, a.c1))
  Fp2(c0: c0, c1: fpDouble(ab))

proc fp2MulByNonResidue*(a: Fp2): Fp2 {.inline.} =
  # Multiply by xi = (1 + u): (c0 - c1, c0 + c1)
  Fp2(c0: fpSub(a.c0, a.c1), c1: fpAdd(a.c0, a.c1))

proc fp2MulByFp*(a: Fp2, s: Fp): Fp2 {.inline.} =
  Fp2(c0: fpMul(a.c0, s), c1: fpMul(a.c1, s))

proc fp2Inv*(a: Fp2): Fp2 =
  let t0 = fpAdd(fpSq(a.c0), fpSq(a.c1))
  let inv = fpInv(t0)
  Fp2(c0: fpMul(a.c0, inv), c1: fpMul(fpNeg(a.c1), inv))

# ---------------------------------------------------------------------------
# Fp6 = Fp2[v] / (v^3 - xi), xi = 1 + u
# ---------------------------------------------------------------------------
proc fp6Zero*(): Fp6 {.inline.} =
  Fp6(c0: fp2Zero(), c1: fp2Zero(), c2: fp2Zero())

proc fp6One*(): Fp6 {.inline.} =
  Fp6(c0: fp2One(), c1: fp2Zero(), c2: fp2Zero())

proc fp6Eq*(a, b: Fp6): bool {.inline.} =
  fp2Eq(a.c0, b.c0) and fp2Eq(a.c1, b.c1) and fp2Eq(a.c2, b.c2)

proc fp6Add*(a, b: Fp6): Fp6 {.inline.} =
  Fp6(c0: fp2Add(a.c0, b.c0), c1: fp2Add(a.c1, b.c1), c2: fp2Add(a.c2, b.c2))

proc fp6Sub*(a, b: Fp6): Fp6 {.inline.} =
  Fp6(c0: fp2Sub(a.c0, b.c0), c1: fp2Sub(a.c1, b.c1), c2: fp2Sub(a.c2, b.c2))

proc fp6Neg*(a: Fp6): Fp6 {.inline.} =
  Fp6(c0: fp2Neg(a.c0), c1: fp2Neg(a.c1), c2: fp2Neg(a.c2))

proc fp6MulByV*(a: Fp6): Fp6 {.inline.} =
  Fp6(c0: fp2MulByNonResidue(a.c2), c1: a.c0, c2: a.c1)

proc fp6Mul*(a, b: Fp6): Fp6 =
  let v0 = fp2Mul(a.c0, b.c0)
  let v1 = fp2Mul(a.c1, b.c1)
  let v2 = fp2Mul(a.c2, b.c2)

  let t1 = fp2Sub(fp2Sub(fp2Mul(fp2Add(a.c1, a.c2), fp2Add(b.c1, b.c2)), v1), v2)
  let c0 = fp2Add(v0, fp2MulByNonResidue(t1))

  let t2 = fp2Sub(fp2Sub(fp2Mul(fp2Add(a.c0, a.c1), fp2Add(b.c0, b.c1)), v0), v1)
  let c1 = fp2Add(t2, fp2MulByNonResidue(v2))

  let t3 = fp2Sub(fp2Sub(fp2Mul(fp2Add(a.c0, a.c2), fp2Add(b.c0, b.c2)), v0), v2)
  let c2 = fp2Add(t3, v1)
  Fp6(c0: c0, c1: c1, c2: c2)

proc fp6Sq*(a: Fp6): Fp6 =
  let s0 = fp2Sq(a.c0)
  let ab = fp2Mul(a.c0, a.c1)
  let s1 = fp2Add(ab, ab)
  let s2 = fp2Sq(fp2Add(fp2Sub(a.c0, a.c1), a.c2))
  let bc = fp2Mul(a.c1, a.c2)
  let s3 = fp2Add(bc, bc)
  let s4 = fp2Sq(a.c2)
  let c0 = fp2Add(s0, fp2MulByNonResidue(s3))
  let c1 = fp2Add(s1, fp2MulByNonResidue(s4))
  let c2 = fp2Sub(fp2Add(fp2Add(s1, s2), s3), fp2Add(s0, s4))
  Fp6(c0: c0, c1: c1, c2: c2)

proc fp6Inv*(a: Fp6): Fp6 =
  let c0 = fp2Sub(fp2Sq(a.c0), fp2MulByNonResidue(fp2Mul(a.c1, a.c2)))
  let c1 = fp2Sub(fp2MulByNonResidue(fp2Sq(a.c2)), fp2Mul(a.c0, a.c1))
  let c2 = fp2Sub(fp2Sq(a.c1), fp2Mul(a.c0, a.c2))
  let t = fp2Add(fp2Mul(a.c0, c0), fp2MulByNonResidue(fp2Add(fp2Mul(a.c2, c1), fp2Mul(a.c1, c2))))
  let inv = fp2Inv(t)
  Fp6(c0: fp2Mul(c0, inv), c1: fp2Mul(c1, inv), c2: fp2Mul(c2, inv))

# ---------------------------------------------------------------------------
# Fp12 = Fp6[w] / (w^2 - v)
# ---------------------------------------------------------------------------
proc fp12One*(): Fp12 {.inline.} =
  Fp12(c0: fp6One(), c1: fp6Zero())

proc fp12Eq*(a, b: Fp12): bool {.inline.} =
  fp6Eq(a.c0, b.c0) and fp6Eq(a.c1, b.c1)

proc fp12Conj*(a: Fp12): Fp12 {.inline.} =
  Fp12(c0: a.c0, c1: fp6Neg(a.c1))

proc fp12Mul*(a, b: Fp12): Fp12 =
  let v0 = fp6Mul(a.c0, b.c0)
  let v1 = fp6Mul(a.c1, b.c1)
  let c0 = fp6Add(v0, fp6MulByV(v1))
  let c1 = fp6Sub(fp6Sub(fp6Mul(fp6Add(a.c0, a.c1), fp6Add(b.c0, b.c1)), v0), v1)
  Fp12(c0: c0, c1: c1)

proc fp12Sq*(a: Fp12): Fp12 =
  let ab = fp6Mul(a.c0, a.c1)
  let c0 = fp6Sub(fp6Mul(fp6Add(a.c0, a.c1), fp6Add(a.c0, fp6MulByV(a.c1))), fp6Add(ab, fp6MulByV(ab)))
  let c1 = fp6Add(ab, ab)
  Fp12(c0: c0, c1: c1)

proc fp12Inv*(a: Fp12): Fp12 =
  let t = fp6Sub(fp6Sq(a.c0), fp6MulByV(fp6Sq(a.c1)))
  let inv = fp6Inv(t)
  Fp12(c0: fp6Mul(a.c0, inv), c1: fp6Mul(fp6Neg(a.c1), inv))

proc fp12MulBy014*(f: Fp12, c0, c1, c4: Fp2): Fp12 =
  # Multiply f by sparse element (c0 + c1*v) + (c4*v)*w
  let a = Fp6(c0: fp2Mul(f.c0.c0, c0), c1: fp2Mul(f.c0.c1, c1), c2: fp2Zero())
  let aa = fp6Mul(f.c0, Fp6(c0: c0, c1: c1, c2: fp2Zero()))
  let bb = Fp6(c0: fp2MulByNonResidue(fp2Mul(f.c1.c2, c4)), c1: fp2Mul(f.c1.c0, c4), c2: fp2Mul(f.c1.c1, c4))
  let o = fp2Add(c1, c4)
  let t0 = fp6Mul(fp6Add(f.c0, f.c1), Fp6(c0: c0, c1: o, c2: fp2Zero()))
  let newC1 = fp6Sub(fp6Sub(t0, aa), bb)
  let newC0 = fp6Add(aa, fp6MulByV(bb))
  discard a
  Fp12(c0: newC0, c1: newC1)

proc fp12Frob1*(a: Fp12): Fp12 =
  let g1 = Fp2(c0: GAMMA1_X[0], c1: GAMMA1_Y[0])
  let g2 = Fp2(c0: GAMMA1_X[1], c1: GAMMA1_Y[1])
  let g3 = Fp2(c0: GAMMA1_X[2], c1: GAMMA1_Y[2])
  let g4 = Fp2(c0: GAMMA1_X[3], c1: GAMMA1_Y[3])
  let g5 = Fp2(c0: GAMMA1_X[4], c1: GAMMA1_Y[4])
  Fp12(
    c0: Fp6(
      c0: fp2Conj(a.c0.c0),
      c1: fp2Mul(fp2Conj(a.c0.c1), g2),
      c2: fp2Mul(fp2Conj(a.c0.c2), g4)
    ),
    c1: Fp6(
      c0: fp2Mul(fp2Conj(a.c1.c0), g1),
      c1: fp2Mul(fp2Conj(a.c1.c1), g3),
      c2: fp2Mul(fp2Conj(a.c1.c2), g5)
    )
  )

proc fp12Frob2*(a: Fp12): Fp12 =
  Fp12(
    c0: Fp6(
      c0: a.c0.c0,
      c1: fp2MulByFp(a.c0.c1, GAMMA2_X[1]),
      c2: fp2MulByFp(a.c0.c2, GAMMA2_X[3])
    ),
    c1: Fp6(
      c0: fp2MulByFp(a.c1.c0, GAMMA2_X[0]),
      c1: fp2MulByFp(a.c1.c1, GAMMA2_X[2]),
      c2: fp2MulByFp(a.c1.c2, GAMMA2_X[4])
    )
  )

# ---------------------------------------------------------------------------
# G1 Jacobian Point Arithmetic (E: y^2 = x^3 + 4 over Fp)
# ---------------------------------------------------------------------------
proc g1Inf*(): G1Point {.inline.} =
  G1Point(x: FP_ONE, y: FP_ONE, z: FP_ZERO)

proc g1Gen*(): G1Point {.inline.} =
  G1Point(x: G1_X_MONT, y: G1_Y_MONT, z: FP_ONE)

proc g1IsInf*(p: G1Point): bool {.inline.} =
  fpIsZero(p.z)

proc g1Neg*(p: G1Point): G1Point {.inline.} =
  if g1IsInf(p): return p
  G1Point(x: p.x, y: fpNeg(p.y), z: p.z)

proc g1Double*(p: G1Point): G1Point =
  if g1IsInf(p) or fpIsZero(p.y): return g1Inf()
  let a = fpSq(p.x)
  let b = fpSq(p.y)
  let c = fpSq(b)
  let xb = fpAdd(p.x, b)
  var d = fpSub(fpSq(xb), fpAdd(a, c))
  d = fpDouble(d)
  let e = fpAdd(fpDouble(a), a)
  let f = fpSq(e)
  let x3 = fpSub(f, fpDouble(d))
  let c8 = fpDouble(fpDouble(fpDouble(c)))
  let y3 = fpSub(fpMul(e, fpSub(d, x3)), c8)
  let z3 = fpDouble(fpMul(p.y, p.z))
  G1Point(x: x3, y: y3, z: z3)

proc g1Add*(p, q: G1Point): G1Point =
  if g1IsInf(p): return q
  if g1IsInf(q): return p
  let z1z1 = fpSq(p.z)
  let z2z2 = fpSq(q.z)
  let u1 = fpMul(p.x, z2z2)
  let u2 = fpMul(q.x, z1z1)
  let s1 = fpMul(p.y, fpMul(q.z, z2z2))
  let s2 = fpMul(q.y, fpMul(p.z, z1z1))
  if fpEq(u1, u2):
    if fpEq(s1, s2): return g1Double(p)
    return g1Inf()
  let h = fpSub(u2, u1)
  let i = fpSq(fpDouble(h))
  let j = fpMul(h, i)
  let r = fpDouble(fpSub(s2, s1))
  let v = fpMul(u1, i)
  let x3 = fpSub(fpSub(fpSq(r), j), fpDouble(v))
  let s1j = fpDouble(fpMul(s1, j))
  let y3 = fpSub(fpMul(r, fpSub(v, x3)), s1j)
  let z3 = fpMul(fpSub(fpSub(fpSq(fpAdd(p.z, q.z)), z1z1), z2z2), h)
  G1Point(x: x3, y: y3, z: z3)

proc g1ToAffine*(p: G1Point): G1Point =
  if g1IsInf(p): return g1Inf()
  let zInv = fpInv(p.z)
  let zInv2 = fpSq(zInv)
  let zInv3 = fpMul(zInv2, zInv)
  G1Point(x: fpMul(p.x, zInv2), y: fpMul(p.y, zInv3), z: FP_ONE)

proc g1Eq*(p, q: G1Point): bool =
  let pa = g1ToAffine(p)
  let qa = g1ToAffine(q)
  if g1IsInf(pa) and g1IsInf(qa): return true
  if g1IsInf(pa) or g1IsInf(qa): return false
  fpEq(pa.x, qa.x) and fpEq(pa.y, qa.y)

proc g1Mul*(p: G1Point, scalarMont: Fr): G1Point =
  let k = frFromMont(scalarMont)
  result = g1Inf()
  var q = p
  for i in 0 ..< 8:
    var w = k[i]
    for b in 0 ..< 32:
      if (w and 1'u32) != 0'u32:
        result = g1Add(result, q)
      q = g1Double(q)
      w = w shr 1

# ---------------------------------------------------------------------------
# G2 Jacobian Point Arithmetic (E': y^2 = x^3 + 4*(1+u) over Fp2)
# ---------------------------------------------------------------------------
proc g2Inf*(): G2Point {.inline.} =
  G2Point(x: fp2One(), y: fp2One(), z: fp2Zero())

proc g2Gen*(): G2Point {.inline.} =
  G2Point(
    x: Fp2(c0: G2_X0_MONT, c1: G2_X1_MONT),
    y: Fp2(c0: G2_Y0_MONT, c1: G2_Y1_MONT),
    z: fp2One()
  )

proc g2IsInf*(p: G2Point): bool {.inline.} =
  fp2IsZero(p.z)

proc g2Double*(p: G2Point): G2Point =
  if g2IsInf(p) or fp2IsZero(p.y): return g2Inf()
  let a = fp2Sq(p.x)
  let b = fp2Sq(p.y)
  let c = fp2Sq(b)
  let xb = fp2Add(p.x, b)
  var d = fp2Sub(fp2Sq(xb), fp2Add(a, c))
  d = fp2Add(d, d)
  let e = fp2Add(fp2Add(a, a), a)
  let f = fp2Sq(e)
  let x3 = fp2Sub(f, fp2Add(d, d))
  var c8 = fp2Add(c, c)
  c8 = fp2Add(c8, c8)
  c8 = fp2Add(c8, c8)
  let y3 = fp2Sub(fp2Mul(e, fp2Sub(d, x3)), c8)
  var z3 = fp2Mul(p.y, p.z)
  z3 = fp2Add(z3, z3)
  G2Point(x: x3, y: y3, z: z3)

proc g2Add*(p, q: G2Point): G2Point =
  if g2IsInf(p): return q
  if g2IsInf(q): return p
  let z1z1 = fp2Sq(p.z)
  let z2z2 = fp2Sq(q.z)
  let u1 = fp2Mul(p.x, z2z2)
  let u2 = fp2Mul(q.x, z1z1)
  let s1 = fp2Mul(p.y, fp2Mul(q.z, z2z2))
  let s2 = fp2Mul(q.y, fp2Mul(p.z, z1z1))
  if fp2Eq(u1, u2):
    if fp2Eq(s1, s2): return g2Double(p)
    return g2Inf()
  let h = fp2Sub(u2, u1)
  let hh = fp2Add(h, h)
  let i = fp2Sq(hh)
  let j = fp2Mul(h, i)
  let r = fp2Sub(s2, s1)
  let rr = fp2Add(r, r)
  let v = fp2Mul(u1, i)
  let x3 = fp2Sub(fp2Sub(fp2Sq(rr), j), fp2Add(v, v))
  let s1j = fp2Mul(s1, j)
  let y3 = fp2Sub(fp2Mul(rr, fp2Sub(v, x3)), fp2Add(s1j, s1j))
  let z3 = fp2Mul(fp2Sub(fp2Sub(fp2Sq(fp2Add(p.z, q.z)), z1z1), z2z2), h)
  G2Point(x: x3, y: y3, z: z3)

proc g2ToAffine*(p: G2Point): G2Point =
  if g2IsInf(p): return g2Inf()
  let zInv = fp2Inv(p.z)
  let zInv2 = fp2Sq(zInv)
  let zInv3 = fp2Mul(zInv2, zInv)
  G2Point(x: fp2Mul(p.x, zInv2), y: fp2Mul(p.y, zInv3), z: fp2One())

proc g2Mul*(p: G2Point, scalarMont: Fr): G2Point =
  let k = frFromMont(scalarMont)
  result = g2Inf()
  var q = p
  for i in 0 ..< 8:
    var w = k[i]
    for b in 0 ..< 32:
      if (w and 1'u32) != 0'u32:
        result = g2Add(result, q)
      q = g2Double(q)
      w = w shr 1

# ---------------------------------------------------------------------------
# Optimal Ate Pairing e(P in G1, Q in G2) -> Fp12 (M-type twist)
# ---------------------------------------------------------------------------
proc lineDouble(r: var G2Point, p: G1Point): array[3, Fp2] =
  # Evaluates tangent line at R at affine P, and sets R = 2R (Jacobian)
  let tmp0 = fp2Sq(r.x)
  let tmp1 = fp2Sq(r.y)
  let tmp2 = fp2Sq(tmp1)
  let tmp3 = fp2Sub(fp2Sub(fp2Sq(fp2Add(tmp1, r.x)), tmp0), tmp2)
  let tmp3x2 = fp2Add(tmp3, tmp3)
  let tmp4 = fp2Add(fp2Add(tmp0, tmp0), tmp0)
  let tmp6 = fp2Add(r.x, tmp4)
  let tmp5 = fp2Sq(tmp4)
  let zSquared = fp2Sq(r.z)

  let newX = fp2Sub(tmp5, fp2Add(tmp3x2, tmp3x2))
  let newZ = fp2Sub(fp2Sub(fp2Sq(fp2Add(r.z, r.y)), tmp1), zSquared)
  var newY = fp2Mul(fp2Sub(tmp3x2, newX), tmp4)
  var t2x8 = fp2Add(tmp2, tmp2)
  t2x8 = fp2Add(t2x8, t2x8)
  t2x8 = fp2Add(t2x8, t2x8)
  newY = fp2Sub(newY, t2x8)

  let c0 = fp2Sub(fp2Sub(fp2Sq(tmp6), tmp0), tmp5)
  let t1x4 = fp2Add(fp2Add(tmp1, tmp1), fp2Add(tmp1, tmp1))
  let c0_final = fp2Sub(c0, t1x4)
  let c1 = fp2MulByFp(fp2Mul(tmp4, zSquared), fpNeg(fpAdd(p.x, p.x)))
  let c4 = fp2MulByFp(fp2Mul(newZ, zSquared), fpAdd(p.y, p.y))

  r = G2Point(x: newX, y: newY, z: newZ)
  result = [c0_final, c1, c4]

proc lineAdd(r: var G2Point, qAff: G2Point, p: G1Point): array[3, Fp2] =
  let z1Sq = fp2Sq(r.z)
  let t1 = fp2Mul(qAff.x, z1Sq)
  let t2 = fp2Mul(qAff.y, fp2Mul(r.z, z1Sq))
  let t3 = fp2Sub(t1, r.x)
  let t4 = fp2Sub(t2, r.y)
  let t5 = fp2Sq(t3)
  let t6 = fp2Mul(t5, t3)
  let t7 = fp2Mul(r.x, t5)
  let t8 = fp2Sub(fp2Sq(t4), fp2Add(t6, fp2Add(t7, t7)))

  let newX = t8
  let newY = fp2Sub(fp2Mul(t4, fp2Sub(t7, t8)), fp2Mul(r.y, t6))
  let newZ = fp2Mul(r.z, t3)

  let c0 = fp2Sub(fp2Mul(t4, qAff.x), fp2Mul(newZ, qAff.y))
  let c1 = fp2MulByFp(t4, fpNeg(p.x))
  let c4 = fp2MulByFp(newZ, p.y)

  r = G2Point(x: newX, y: newY, z: newZ)
  result = [c0, c1, c4]

proc fp12ExpAbsX(f: Fp12): Fp12 =
  result = fp12One()
  for bit in countdown(63, 0):
    result = fp12Sq(result)
    if ((BLS_X_ABS shr bit) and 1'u64) != 0'u64:
      result = fp12Mul(result, f)

proc millerLoop(pIn: G1Point, qIn: G2Point): Fp12 =
  let p = g1ToAffine(pIn)
  let q = g2ToAffine(qIn)
  if g1IsInf(p) or g2IsInf(q):
    return fp12One()
  var r = q
  var f = fp12One()
  for bit in countdown(62, 0):
    f = fp12Sq(f)
    let ld = lineDouble(r, p)
    f = fp12MulBy014(f, ld[0], ld[1], ld[2])
    if ((BLS_X_ABS shr bit) and 1'u64) != 0'u64:
      let la = lineAdd(r, q, p)
      f = fp12MulBy014(f, la[0], la[1], la[2])
  # Account for negative curve parameter x = -BLS_X_ABS
  fp12Conj(f)

proc finalExp*(f: Fp12): Fp12 =
  # Easy part: f^{(p^6 - 1)(p^2 + 1)}
  let fInv = fp12Inv(f)
  let fConj = fp12Conj(f)
  let t0 = fp12Mul(fConj, fInv)
  let easy = fp12Mul(fp12Frob2(t0), t0)

  # Hard part (HHT2020): easy^{3 * (p^4 - p^2 + 1) / r}
  let x0 = fp12Conj(fp12ExpAbsX(easy)) # easy^z
  let t1 = fp12Mul(x0, fp12Conj(easy))  # easy^{z - 1}
  let t2 = fp12Mul(fp12Conj(fp12ExpAbsX(t1)), fp12Conj(t1)) # easy^{(z-1)^2}
  let t3 = fp12Mul(fp12Conj(fp12ExpAbsX(t2)), fp12Frob1(t2)) # t2^{z + p}
  let t4a = fp12Conj(fp12ExpAbsX(t3))
  let t4b = fp12Conj(fp12ExpAbsX(t4a)) # t3^{z^2}
  let t4 = fp12Mul(t4b, fp12Mul(fp12Frob2(t3), fp12Conj(t3))) # t3^{z^2 + p^2 - 1}
  let e3 = fp12Mul(fp12Sq(easy), easy)
  fp12Mul(t4, e3)

proc pairing*(p: G1Point, q: G2Point): Fp12 =
  finalExp(millerLoop(p, q))
