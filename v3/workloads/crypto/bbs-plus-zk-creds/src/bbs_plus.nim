import bls12381

const NUM_ATTRS* = 8

proc xxh64(input: pointer, len: csize_t, seed: uint64): uint64 {.importc: "XXH64", cdecl.}
proc bbsGcReset*() {.importc: "bbs_gc_reset", cdecl.}
proc bbsMmStoreGen(slot: int32, src: pointer) {.importc: "bbs_mm_store_gen", cdecl.}
proc bbsMmLoadGen(slot: int32, dst: pointer) {.importc: "bbs_mm_load_gen", cdecl.}
proc bbsGcRegisterAttr(idx: int32, disclosed: int32, digest: uint64) {.importc: "bbs_gc_register_attr", cdecl.}
proc bbsGcCommitTranscript(credId: int32, numAttrs: int32, numDisclosed: int32, cLo: uint64, cHi: uint64): uint64 {.importc: "bbs_gc_commit_transcript", cdecl.}

type
  BbsPublicKey* = object
    w*: G2Point

  BbsSignature* = object
    a*: G1Point
    e*: Fr
    s*: Fr

  BbsProof* = object
    aPrime*: G1Point
    aBar*: G1Point
    d*: G1Point
    c*: Fr
    eHat*: Fr
    r2Hat*: Fr
    r3Hat*: Fr
    sPrimeHat*: Fr
    mHat*: array[NUM_ATTRS, Fr]
    disclosedMask*: uint32

proc splitmix64(state: var uint64): uint64 =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc hashToFr*(seed: uint64, tag: uint64): Fr =
  var s = seed xor (tag * 0x9e3779b97f4a7c15'u64)
  var bytes: array[32, uint8]
  for i in 0 ..< 4:
    let v = splitmix64(s)
    for b in 0 ..< 8:
      bytes[i * 8 + b] = uint8((v shr (b * 8)) and 0xFF'u64)
  frFromBytes32(bytes)

proc serializeG1(pIn: G1Point, buf: var array[96, uint8]) =
  let p = g1ToAffine(pIn)
  for i in 0 ..< 12:
    let vx = p.x[i]
    let vy = p.y[i]
    buf[i * 4 + 0] = uint8(vx and 0xFF'u32)
    buf[i * 4 + 1] = uint8((vx shr 8) and 0xFF'u32)
    buf[i * 4 + 2] = uint8((vx shr 16) and 0xFF'u32)
    buf[i * 4 + 3] = uint8((vx shr 24) and 0xFF'u32)
    buf[48 + i * 4 + 0] = uint8(vy and 0xFF'u32)
    buf[48 + i * 4 + 1] = uint8((vy shr 8) and 0xFF'u32)
    buf[48 + i * 4 + 2] = uint8((vy shr 16) and 0xFF'u32)
    buf[48 + i * 4 + 3] = uint8((vy shr 24) and 0xFF'u32)

proc deserializeG1(buf: array[96, uint8]): G1Point =
  var x: Fp
  var y: Fp
  for i in 0 ..< 12:
    x[i] = uint32(buf[i * 4]) or (uint32(buf[i * 4 + 1]) shl 8) or
           (uint32(buf[i * 4 + 2]) shl 16) or (uint32(buf[i * 4 + 3]) shl 24)
    y[i] = uint32(buf[48 + i * 4]) or (uint32(buf[48 + i * 4 + 1]) shl 8) or
           (uint32(buf[48 + i * 4 + 2]) shl 16) or (uint32(buf[48 + i * 4 + 3]) shl 24)
  G1Point(x: x, y: y, z: FP_ONE)

proc initGeneratorsInMultiMem*(seed: uint64) =
  # Generate H_0 (blinding generator) + H_1..H_NUM_ATTRS and store in auxiliary Wasm memory 1
  for slot in 0 .. NUM_ATTRS:
    let scalar = hashToFr(seed, uint64(100 + slot))
    let pt = g1Mul(g1Gen(), scalar)
    var buf: array[96, uint8]
    serializeG1(pt, buf)
    bbsMmStoreGen(int32(slot), addr buf[0])

proc loadGenerator(slot: int): G1Point =
  var buf: array[96, uint8]
  bbsMmLoadGen(int32(slot), addr buf[0])
  deserializeG1(buf)

proc computeChallenge(
    aPrime, aBar, d, t1, t2: G1Point,
    attrs: array[NUM_ATTRS, Fr],
    disclosedMask: uint32
): Fr =
  var acc1 = 0x9e3779b97f4a7c15'u64
  var acc2 = 0x517cc1b727220a95'u64
  let pts = [aPrime, aBar, d, t1, t2]
  for idx in 0 ..< 5:
    var buf: array[96, uint8]
    serializeG1(pts[idx], buf)
    acc1 = xxh64(addr buf[0], 96, acc1 xor uint64(idx + 1))
    acc2 = xxh64(addr buf[0], 96, acc2 xor uint64((idx + 1) * 131))
  for i in 0 ..< NUM_ATTRS:
    if (disclosedMask and (1'u32 shl i)) != 0'u32:
      var raw = frFromMont(attrs[i])
      acc1 = xxh64(addr raw[0], 32, acc1 xor uint64(i + 17))
      acc2 = xxh64(addr raw[0], 32, acc2 xor uint64(i * 37 + 5))
  var bytes: array[32, uint8]
  var s1 = acc1
  var s2 = acc2
  for i in 0 ..< 2:
    let v1 = splitmix64(s1)
    let v2 = splitmix64(s2)
    for b in 0 ..< 8:
      bytes[i * 8 + b] = uint8((v1 shr (b * 8)) and 0xFF'u64)
      bytes[16 + i * 8 + b] = uint8((v2 shr (b * 8)) and 0xFF'u64)
  frFromBytes32(bytes)

proc bbsSign*(sk: Fr, attrs: array[NUM_ATTRS, Fr], nonceSeed: uint64): BbsSignature =
  let e = hashToFr(nonceSeed, 1'u64)
  let s = hashToFr(nonceSeed, 2'u64)
  let h0 = loadGenerator(0)
  var b = g1Add(g1Gen(), g1Mul(h0, s))
  for i in 0 ..< NUM_ATTRS:
    let hi = loadGenerator(i + 1)
    b = g1Add(b, g1Mul(hi, attrs[i]))
  let expInv = frInv(frAdd(sk, e))
  let a = g1Mul(b, expInv)
  BbsSignature(a: a, e: e, s: s)

proc bbsVerifySig*(pk: BbsPublicKey, sig: BbsSignature, attrs: array[NUM_ATTRS, Fr]): bool =
  let h0 = loadGenerator(0)
  var b = g1Add(g1Gen(), g1Mul(h0, sig.s))
  for i in 0 ..< NUM_ATTRS:
    let hi = loadGenerator(i + 1)
    b = g1Add(b, g1Mul(hi, attrs[i]))
  let lhs = pairing(sig.a, g2Add(pk.w, g2Mul(g2Gen(), sig.e)))
  let rhs = pairing(b, g2Gen())
  fp12Eq(lhs, rhs)

proc bbsCreateProof*(
    sig: BbsSignature,
    attrs: array[NUM_ATTRS, Fr],
    disclosedMask: uint32,
    proofSeed: uint64
): BbsProof =
  let r1 = hashToFr(proofSeed, 10'u64)
  let r2 = hashToFr(proofSeed, 11'u64)
  let r3 = frInv(r1)
  let sPrime = frSub(sig.s, frMul(r2, r3))

  let h0 = loadGenerator(0)
  var b = g1Add(g1Gen(), g1Mul(h0, sig.s))
  for i in 0 ..< NUM_ATTRS:
    let hi = loadGenerator(i + 1)
    b = g1Add(b, g1Mul(hi, attrs[i]))

  let aPrime = g1Mul(sig.a, r1)
  let r1B = g1Mul(b, r1)
  let aBar = g1Add(r1B, g1Neg(g1Mul(aPrime, sig.e)))
  let d = g1Add(r1B, g1Neg(g1Mul(h0, r2)))

  let eTilde = hashToFr(proofSeed, 20'u64)
  let r2Tilde = hashToFr(proofSeed, 21'u64)
  let r3Tilde = hashToFr(proofSeed, 22'u64)
  let sPrimeTilde = hashToFr(proofSeed, 23'u64)

  var mTilde: array[NUM_ATTRS, Fr]
  for i in 0 ..< NUM_ATTRS:
    mTilde[i] = hashToFr(proofSeed, uint64(30 + i))

  let t1 = g1Add(g1Mul(aPrime, eTilde), g1Mul(h0, r2Tilde))
  var t2 = g1Add(g1Mul(d, r3Tilde), g1Mul(h0, sPrimeTilde))
  for i in 0 ..< NUM_ATTRS:
    if (disclosedMask and (1'u32 shl i)) == 0'u32:
      let hi = loadGenerator(i + 1)
      t2 = g1Add(t2, g1Mul(hi, mTilde[i]))

  let c = computeChallenge(aPrime, aBar, d, t1, t2, attrs, disclosedMask)

  let eHat = frSub(eTilde, frMul(c, sig.e))
  let r2Hat = frAdd(r2Tilde, frMul(c, r2))
  let r3Hat = frSub(r3Tilde, frMul(c, r3))
  let sPrimeHat = frAdd(sPrimeTilde, frMul(c, sPrime))
  var mHat: array[NUM_ATTRS, Fr]
  for i in 0 ..< NUM_ATTRS:
    if (disclosedMask and (1'u32 shl i)) == 0'u32:
      mHat[i] = frAdd(mTilde[i], frMul(c, attrs[i]))
    else:
      mHat[i] = FR_ZERO

  BbsProof(
    aPrime: aPrime,
    aBar: aBar,
    d: d,
    c: c,
    eHat: eHat,
    r2Hat: r2Hat,
    r3Hat: r3Hat,
    sPrimeHat: sPrimeHat,
    mHat: mHat,
    disclosedMask: disclosedMask
  )

proc bbsVerifyProof*(
    credId: int32,
    pk: BbsPublicKey,
    proof: BbsProof,
    disclosedAttrs: array[NUM_ATTRS, Fr]
): tuple[ok: bool, gcDigest: uint64] =
  if g1IsInf(proof.aPrime):
    return (false, 0'u64)

  # 1) Pairing check: e(A', W) == e(A_bar, G2)
  let pLeft = pairing(proof.aPrime, pk.w)
  let pRight = pairing(proof.aBar, g2Gen())
  if not fp12Eq(pLeft, pRight):
    return (false, 0'u64)

  let h0 = loadGenerator(0)

  # 2) T1' = eHat * A' + r2Hat * H0 - c * (A_bar - d)
  let aBarMinusD = g1Add(proof.aBar, g1Neg(proof.d))
  let t1Prime = g1Add(
    g1Add(g1Mul(proof.aPrime, proof.eHat), g1Mul(h0, proof.r2Hat)),
    g1Neg(g1Mul(aBarMinusD, proof.c))
  )

  # 3) B_disclosed = G1 + sum_{i in D} m_i * H_{i+1}
  #    T2' = r3Hat * d + sPrimeHat * H0 + sum_{j in U} mHat_j * H_{j+1} + c * B_disclosed
  var bDisc = g1Gen()
  var t2Prime = g1Add(g1Mul(proof.d, proof.r3Hat), g1Mul(h0, proof.sPrimeHat))
  var numDisclosed: int32 = 0
  for i in 0 ..< NUM_ATTRS:
    let isDisc = (proof.disclosedMask and (1'u32 shl i)) != 0'u32
    let hi = loadGenerator(i + 1)
    if isDisc:
      numDisclosed += 1
      bDisc = g1Add(bDisc, g1Mul(hi, disclosedAttrs[i]))
      var raw = frFromMont(disclosedAttrs[i])
      let attrHash = xxh64(addr raw[0], 32, uint64(0xB85000 + i))
      bbsGcRegisterAttr(int32(i), 1'i32, attrHash)
    else:
      t2Prime = g1Add(t2Prime, g1Mul(hi, proof.mHat[i]))
      bbsGcRegisterAttr(int32(i), 0'i32, 0'u64)

  t2Prime = g1Add(t2Prime, g1Mul(bDisc, proof.c))

  # 4) Recompute Fiat-Shamir challenge and verify equality
  let cPrime = computeChallenge(
    proof.aPrime, proof.aBar, proof.d, t1Prime, t2Prime,
    disclosedAttrs, proof.disclosedMask
  )
  if not frEq(cPrime, proof.c):
    return (false, 0'u64)

  let cRaw = frFromMont(proof.c)
  let cLo = uint64(cRaw[0]) or (uint64(cRaw[1]) shl 32)
  let cHi = uint64(cRaw[2]) or (uint64(cRaw[3]) shl 32)
  let gcDigest = bbsGcCommitTranscript(credId, int32(NUM_ATTRS), numDisclosed, cLo, cHi)
  (true, gcDigest)
