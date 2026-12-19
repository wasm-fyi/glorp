{.push checks: off.}

import fe5x52, scalar, sha256, secp256k1

proc simd_xor32*(outp: ptr uint8, a: ptr uint8, b: ptr uint8) {.importc, header: "fe_simd.h".}

type
  Bip340Sig* = array[64, uint8]
  XOnlyPk* = array[32, uint8]

proc pubkeyFromSeckey*(skBytes: array[32, uint8], ok: var bool): XOnlyPk =
  var validSk = false
  let d0 = scFromBytesBe(skBytes, validSk)
  if not validSk or scIsZero(d0):
    ok = false
    return default(XOnlyPk)
  let p = ptScalarMulGlv(d0, ptGenerator())
  var px, py: Fe
  if not ptToAffine(p, px, py):
    ok = false
    return default(XOnlyPk)
  ok = true
  return feToBytes(px)

proc signBip340*(msg: array[32, uint8], skBytes: array[32, uint8], auxRand: array[32, uint8], ok: var bool): Bip340Sig =
  var validSk = false
  var d0 = scFromBytesBe(skBytes, validSk)
  if not validSk or scIsZero(d0):
    ok = false
    return default(Bip340Sig)

  let p = ptScalarMulGlv(d0, ptGenerator())
  var px, py: Fe
  if not ptToAffine(p, px, py):
    ok = false
    return default(Bip340Sig)

  let d = if feIsOdd(py): scNeg(d0) else: d0
  let dBytes = scToBytesBe(d)
  let pkBytes = feToBytes(px)

  let auxHash = taggedHash("BIP0340/aux", auxRand)
  var tBytes: array[32, uint8]
  var dMut = dBytes
  var aMut = auxHash
  simd_xor32(addr tBytes[0], addr dMut[0], addr aMut[0])

  var nonceIn: array[96, uint8]
  for i in 0..31:
    nonceIn[i] = tBytes[i]
    nonceIn[32 + i] = pkBytes[i]
    nonceIn[64 + i] = msg[i]
  let randK = taggedHash("BIP0340/nonce", nonceIn)
  let k0 = scReduceBytesBe(randK)
  if scIsZero(k0):
    ok = false
    return default(Bip340Sig)

  let rPt = ptScalarMulGlv(k0, ptGenerator())
  var rx, ry: Fe
  if not ptToAffine(rPt, rx, ry):
    ok = false
    return default(Bip340Sig)

  let k = if feIsOdd(ry): scNeg(k0) else: k0
  let rBytes = feToBytes(rx)

  var chalIn: array[96, uint8]
  for i in 0..31:
    chalIn[i] = rBytes[i]
    chalIn[32 + i] = pkBytes[i]
    chalIn[64 + i] = msg[i]
  let eBytes = taggedHash("BIP0340/challenge", chalIn)
  let e = scReduceBytesBe(eBytes)
  let s = scAdd(k, scMul(e, d))
  let sBytes = scToBytesBe(s)

  var sig: Bip340Sig
  for i in 0..31:
    sig[i] = rBytes[i]
    sig[32 + i] = sBytes[i]
  ok = true
  return sig

proc verifyBip340*(msg: array[32, uint8], pkBytes: XOnlyPk, sig: Bip340Sig): bool =
  var pPt: PointJac
  if not ptLiftX(pkBytes, pPt): return false

  var rBytes, sBytes: array[32, uint8]
  for i in 0..31:
    rBytes[i] = sig[i]
    sBytes[i] = sig[32 + i]

  var validR = false
  let rFe = feFromBytes(rBytes, validR)
  if not validR: return false

  var validS = false
  let s = scFromBytesBe(sBytes, validS)
  if not validS: return false

  var chalIn: array[96, uint8]
  for i in 0..31:
    chalIn[i] = rBytes[i]
    chalIn[32 + i] = pkBytes[i]
    chalIn[64 + i] = msg[i]
  let e = scReduceBytesBe(taggedHash("BIP0340/challenge", chalIn))

  # R' = s*G - e*P using GLV Straus 2-base MSM
  let negE = scNeg(e)
  let scs = [s, negE]
  let pts = [ptGenerator(), pPt]
  let rPt = strausGlvMsm(scs, pts)

  var rx, ry: Fe
  if not ptToAffine(rPt, rx, ry): return false
  if feIsOdd(ry): return false
  return feEq(rx, rFe)

## BIP-340 batch verifier for up to 6 signatures using GLV split-scalar Straus MSM:
## Checks sum(a_i * s_i)*G - sum(a_i * R_i) - sum((a_i * e_i)*P_i) == O.
proc batchVerifyBip340*(
  msgs: openArray[array[32, uint8]],
  pks: openArray[XOnlyPk],
  sigs: openArray[Bip340Sig]
): bool =
  let m = msgs.len
  if m == 0 or m > 6: return false

  var msmScalars: array[1 + 12, Scalar]
  var msmPoints: array[1 + 12, PointJac]
  var sumAs = scZero()
  msmPoints[0] = ptGenerator()

  # Deterministic non-zero randomizers a_i derived via tagged SHA-256
  var seedBuf: array[64, uint8]
  for i in 0..<m:
    for j in 0..31:
      seedBuf[j] = sigs[i][j]
      seedBuf[32 + j] = pks[i][j]
    let aHash = taggedHash("BIP0340/batch", seedBuf)
    let ai = if i == 0: scOne() else:
      let t = scReduceBytesBe(aHash)
      if scIsZero(t): scOne() else: t

    var pPt, rPt: PointJac
    if not ptLiftX(pks[i], pPt): return false

    var rBytes, sBytes: array[32, uint8]
    for j in 0..31:
      rBytes[j] = sigs[i][j]
      sBytes[j] = sigs[i][32 + j]
    if not ptLiftX(rBytes, rPt): return false

    var validS = false
    let si = scFromBytesBe(sBytes, validS)
    if not validS: return false

    var chalIn: array[96, uint8]
    for j in 0..31:
      chalIn[j] = rBytes[j]
      chalIn[32 + j] = pks[i][j]
      chalIn[64 + j] = msgs[i][j]
    let ei = scReduceBytesBe(taggedHash("BIP0340/challenge", chalIn))

    sumAs = scAdd(sumAs, scMul(ai, si))
    # Add (-a_i) * R_i and (-a_i * e_i) * P_i
    msmScalars[1 + 2 * i] = scNeg(ai)
    msmPoints[1 + 2 * i] = rPt
    msmScalars[1 + 2 * i + 1] = scNeg(scMul(ai, ei))
    msmPoints[1 + 2 * i + 1] = pPt

  msmScalars[0] = sumAs
  let res = strausGlvMsm(msmScalars.toOpenArray(0, 2 * m), msmPoints.toOpenArray(0, 2 * m))
  return ptIsInfinity(res)
