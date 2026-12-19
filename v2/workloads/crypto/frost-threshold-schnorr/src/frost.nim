import ristretto

type
  Sha512Ctx {.importc: "crypto_sha512_ctx", header: "monocypher-ed25519.h".} = object
    hash: array[8, uint64]
    input: array[16, uint64]
    input_size: array[2, uint64]
    input_idx: csize_t

proc sha512Init(ctx: ptr Sha512Ctx) {.importc: "crypto_sha512_init", header: "monocypher-ed25519.h".}
proc sha512Update(ctx: ptr Sha512Ctx, msg: ptr uint8, sz: csize_t) {.importc: "crypto_sha512_update", header: "monocypher-ed25519.h".}
proc sha512Final(ctx: ptr Sha512Ctx, hash: ptr uint8) {.importc: "crypto_sha512_final", header: "monocypher-ed25519.h".}

type
  HashTagFn* = proc(tag: cstring, tagLen: int, data: ptr uint8, dlen: int, out64: var array[64, uint8]) {.nimcall.}

  SignerKey* = object
    id*: uint32
    secretShare*: Scalar
    verifyingShare*: GePoint

  FrostCommitment* = object
    id*: uint32
    dNonce*: Scalar
    eNonce*: Scalar
    dPub*: GePoint
    ePub*: GePoint

  FrostSig* = object
    rPoint*: GePoint
    zScalar*: Scalar

const
  FrostCtxStr = "FROST-RISTRETTO255-SHA512-v1"

proc frostHashDomain(tag: cstring, tagLen: int, data: ptr uint8, dlen: int, out64: var array[64, uint8]) =
  var ctx: Sha512Ctx
  sha512Init(addr ctx)
  sha512Update(addr ctx, cast[ptr uint8](cstring(FrostCtxStr)), csize_t(len(FrostCtxStr)))
  sha512Update(addr ctx, cast[ptr uint8](tag), csize_t(tagLen))
  if dlen > 0:
    sha512Update(addr ctx, data, csize_t(dlen))
  sha512Final(addr ctx, addr out64[0])

# Reference-types dispatch table for FROST domain-separated hashers
var gHashDispatch*: array[3, HashTagFn]

proc initFrostDispatch*() =
  gHashDispatch[0] = frostHashDomain
  gHashDispatch[1] = frostHashDomain
  gHashDispatch[2] = frostHashDomain

proc hashToScalar(slot: int, tag: cstring, tagLen: int, buf: openArray[uint8]): Scalar =
  var out64: array[64, uint8]
  gHashDispatch[slot](tag, tagLen, unsafeAddr buf[0], len(buf), out64)
  scReduce64(out64)

proc encodeCommitments(commits: openArray[FrostCommitment], outBuf: var openArray[uint8]): int =
  var pos = 0
  for i in 0 ..< len(commits):
    let id = commits[i].id
    outBuf[pos + 0] = uint8(id and 0xff'u32)
    outBuf[pos + 1] = uint8((id shr 8) and 0xff'u32)
    outBuf[pos + 2] = uint8((id shr 16) and 0xff'u32)
    outBuf[pos + 3] = uint8((id shr 24) and 0xff'u32)
    let db = ristrettoEncode(commits[i].dPub)
    let eb = ristrettoEncode(commits[i].ePub)
    for k in 0 ..< 32: outBuf[pos + 4 + k] = db[k]
    for k in 0 ..< 32: outBuf[pos + 36 + k] = eb[k]
    pos += 68
  pos

# Trusted dealer Shamir secret sharing + Feldman VSS verification
proc dealShares*(
    masterSecret: Scalar,
    t, n: int,
    seed: Scalar,
    signers: var openArray[SignerKey],
    vssCommitments: var openArray[GePoint],
    groupPk: var GePoint
) =
  var coeffs: array[8, Scalar]
  coeffs[0] = masterSecret
  vssCommitments[0] = geScalarMultBase(masterSecret)
  groupPk = vssCommitments[0]

  for k in 1 ..< t:
    var input: array[33, uint8]
    for j in 0 ..< 32: input[j] = seed[j]
    input[32] = uint8(k)
    coeffs[k] = hashToScalar(0, "vss", 3, input)
    vssCommitments[k] = geScalarMultBase(coeffs[k])

  for i in 0 ..< n:
    let id = uint32(i + 1)
    let x = scFromUint(id)
    # Horner evaluation f(id) mod L
    var acc = coeffs[t - 1]
    var k = t - 2
    while k >= 0:
      acc = scAdd(scMul(acc, x), coeffs[k])
      k -= 1
    signers[i].id = id
    signers[i].secretShare = acc
    signers[i].verifyingShare = geScalarMultBase(acc)

proc verifyFeldmanShare*(signer: SignerKey, vss: openArray[GePoint], t: int): bool =
  let x = scFromUint(signer.id)
  var xPow: Scalar
  xPow[0] = 1'u8
  var rhs = vss[0]
  for k in 1 ..< t:
    xPow = scMul(xPow, x)
    rhs = geAdd(rhs, geScalarMult(vss[k], xPow))
  ristrettoEquals(signer.verifyingShare, rhs)

# Compute Lagrange coefficient lambda_i for signer i among participant IDs `ids[0..t-1]`
proc lagrangeCoeff*(ids: openArray[uint32], t, idx: int): Scalar =
  let xi = scFromUint(ids[idx])
  var num: Scalar
  num[0] = 1'u8
  var den: Scalar
  den[0] = 1'u8
  for j in 0 ..< t:
    if j == idx: continue
    let xj = scFromUint(ids[j])
    num = scMul(num, xj)
    den = scMul(den, scSub(xj, xi))
  scMul(num, scInv(den))

# Round 1: Generate deterministic nonce commitment pair (D_i, E_i)
proc round1Commit*(signer: SignerKey, nonceSeed: Scalar): FrostCommitment =
  var bufD: array[68, uint8]
  var bufE: array[68, uint8]
  for i in 0 ..< 32:
    bufD[i] = signer.secretShare[i]
    bufD[32 + i] = nonceSeed[i]
    bufE[i] = signer.secretShare[i]
    bufE[32 + i] = nonceSeed[i] xor 0xa5'u8
  bufD[64] = uint8(signer.id)
  bufE[64] = uint8(signer.id)
  bufD[65] = 1'u8
  bufE[65] = 2'u8

  let d = hashToScalar(0, "nonce", 5, bufD)
  let e = hashToScalar(1, "nonce", 5, bufE)
  result.id = signer.id
  result.dNonce = d
  result.eNonce = e
  result.dPub = geScalarMultBase(d)
  result.ePub = geScalarMultBase(e)

proc computeBindingFactor(
    groupPk: GePoint,
    commitBytes: openArray[uint8],
    commitLen: int,
    msg: openArray[uint8],
    signerId: uint32
): Scalar =
  var h4, h5: array[64, uint8]
  gHashDispatch[0]("msg", 3, unsafeAddr msg[0], len(msg), h4)
  gHashDispatch[1]("com", 3, unsafeAddr commitBytes[0], commitLen, h5)

  var rhoIn: array[164, uint8]
  let pkBytes = ristrettoEncode(groupPk)
  for i in 0 ..< 32: rhoIn[i] = pkBytes[i]
  for i in 0 ..< 64: rhoIn[32 + i] = h4[i]
  for i in 0 ..< 64: rhoIn[96 + i] = h5[i]
  rhoIn[160] = uint8(signerId and 0xff'u32)
  rhoIn[161] = uint8((signerId shr 8) and 0xff'u32)
  rhoIn[162] = uint8((signerId shr 16) and 0xff'u32)
  rhoIn[163] = uint8((signerId shr 24) and 0xff'u32)
  hashToScalar(2, "rho", 3, rhoIn)

proc computeChallenge*(rPoint, groupPk: GePoint, msg: openArray[uint8]): Scalar =
  var buf: array[128, uint8]
  let rb = ristrettoEncode(rPoint)
  let pkb = ristrettoEncode(groupPk)
  for i in 0 ..< 32: buf[i] = rb[i]
  for i in 0 ..< 32: buf[32 + i] = pkb[i]
  let mlen = if len(msg) > 64: 64 else: len(msg)
  for i in 0 ..< mlen: buf[64 + i] = msg[i]
  var out64: array[64, uint8]
  gHashDispatch[2]("chal", 4, unsafeAddr buf[0], 64 + mlen, out64)
  scReduce64(out64)

# Round 2 + Aggregation + Malicious Share Detection
proc frostSignAndAggregate*(
    groupPk: GePoint,
    signers: openArray[SignerKey],
    commits: openArray[FrostCommitment],
    msg: openArray[uint8],
    corruptIdx: int,
    badDetectedIdx: var int,
    sigOut: var FrostSig
): bool =
  let t = len(signers)
  var ids: array[8, uint32]
  for i in 0 ..< t: ids[i] = signers[i].id

  var commitBytes: array[544, uint8]
  let clen = encodeCommitments(commits, commitBytes)

  var rhos: array[8, Scalar]
  var rTotal = geIdentity()
  for i in 0 ..< t:
    rhos[i] = computeBindingFactor(groupPk, commitBytes, clen, msg, commits[i].id)
    let r_i = geAdd(commits[i].dPub, geScalarMult(commits[i].ePub, rhos[i]))
    rTotal = geAdd(rTotal, r_i)

  let c = computeChallenge(rTotal, groupPk, msg)

  var partials: array[8, Scalar]
  var lambdas: array[8, Scalar]
  for i in 0 ..< t:
    lambdas[i] = lagrangeCoeff(ids, t, i)
    let dPlusERho = scAdd(commits[i].dNonce, scMul(commits[i].eNonce, rhos[i]))
    let lc = scMul(lambdas[i], c)
    partials[i] = scAdd(dPlusERho, scMul(lc, signers[i].secretShare))

  # Inject malicious share if requested for fault-detection test
  if corruptIdx >= 0 and corruptIdx < t:
    partials[corruptIdx][0] = partials[corruptIdx][0] xor 0x01'u8

  # Verify each partial signature share individually:
  # [z_i]B == D_i + [rho_i]E_i + [lambda_i * c]Y_i
  badDetectedIdx = -1
  var zAgg: Scalar
  for i in 0 ..< t:
    let lhs = geScalarMultBase(partials[i])
    let r_i = geAdd(commits[i].dPub, geScalarMult(commits[i].ePub, rhos[i]))
    let lc = scMul(lambdas[i], c)
    let rhs = geAdd(r_i, geScalarMult(signers[i].verifyingShare, lc))
    if not ristrettoEquals(lhs, rhs):
      badDetectedIdx = i
      return false
    zAgg = scAdd(zAgg, partials[i])

  sigOut = FrostSig(rPoint: rTotal, zScalar: zAgg)
  true

proc frostVerifyGroup*(groupPk: GePoint, msg: openArray[uint8], sig: FrostSig): bool =
  let c = computeChallenge(sig.rPoint, groupPk, msg)
  let lhs = geScalarMultBase(sig.zScalar)
  let rhs = geAdd(sig.rPoint, geScalarMult(groupPk, c))
  ristrettoEquals(lhs, rhs)

proc quantizeTrustScore*(validShares, totalShares: int): uint32 {.noinline.} =
  # Exercises nontrapping float-to-int saturating conversion (i32.trunc_sat_f64_u)
  let ratio = (float64(validShares) * 1000.0) / float64(totalShares)
  uint32(ratio)
