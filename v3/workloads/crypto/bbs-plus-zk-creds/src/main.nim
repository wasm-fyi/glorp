import panicoverride
import bls12381
import bbs_plus

proc glorpHeapReset() {.importc: "glorp_heap_reset", cdecl.}
proc trap() {.importc: "__builtin_trap", nodecl.}

proc benchmark*(): uint64 {.exportc, cdecl.} =
  glorpHeapReset()
  bbsGcReset()

  # 1) Verify BLS12-381 bilinearity e(2*G1, 3*G2) == e(3*G1, 2*G2) != 1
  var s2: Fr = [2'u32, 0, 0, 0, 0, 0, 0, 0]
  var s3: Fr = [3'u32, 0, 0, 0, 0, 0, 0, 0]
  let m2 = frToMont(s2)
  let m3 = frToMont(s3)
  let eA = pairing(g1Mul(g1Gen(), m2), g2Mul(g2Gen(), m3))
  let eB = pairing(g1Mul(g1Gen(), m3), g2Mul(g2Gen(), m2))
  if not fp12Eq(eA, eB) or fp12Eq(eA, fp12One()):
    trap()

  # 2) Initialize BBS+ issuer generators in auxiliary Wasm memory 1
  initGeneratorsInMultiMem(0x424253504C555331'u64)

  let sk = hashToFr(0x1550E20001'u64, 7'u64)
  let pk = BbsPublicKey(w: g2Mul(g2Gen(), sk))

  var acc: uint64 = 0x517cc1b727220a95'u64
  let masks = [0b10100101'u32, 0b00111100'u32]

  for round in 0 ..< 2:
    var attrs: array[NUM_ATTRS, Fr]
    for i in 0 ..< NUM_ATTRS:
      attrs[i] = hashToFr(uint64(0xC0ED0000 + round * 100), uint64(i))

    let sig = bbsSign(sk, attrs, uint64(0x5160000 + round))
    if not bbsVerifySig(pk, sig, attrs):
      trap()

    let mask = masks[round]
    let proof = bbsCreateProof(sig, attrs, mask, uint64(0x99000 + round))

    # Disclosed attributes only (hidden attributes zeroed out on verifier side)
    var disclosed: array[NUM_ATTRS, Fr]
    for i in 0 ..< NUM_ATTRS:
      if (mask and (1'u32 shl i)) != 0'u32:
        disclosed[i] = attrs[i]
      else:
        disclosed[i] = FR_ZERO

    let res = bbsVerifyProof(int32(round + 1), pk, proof, disclosed)
    if not res.ok:
      trap()
    acc = (acc * 1099511628211'u64) xor res.gcDigest

    # Verify tamper rejection when a disclosed attribute is altered
    var tampered = disclosed
    for i in 0 ..< NUM_ATTRS:
      if (mask and (1'u32 shl i)) != 0'u32:
        tampered[i] = frAdd(tampered[i], FR_ONE)
        break
    let badRes = bbsVerifyProof(int32(round + 10), pk, proof, tampered)
    if badRes.ok:
      trap()

  acc
