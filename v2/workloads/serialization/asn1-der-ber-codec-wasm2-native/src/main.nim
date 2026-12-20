{.push checks: off.}

# Entry point for asn1-der-ber-codec (Wasm 1.0 MVP, Nim -> clang -flto).
# Exercises ITU-T X.690 ASN.1 DER/BER encoding, strict canonical DER validation,
# adversarial rejection of non-minimal/non-canonical encodings, BER-to-DER canonicalization,
# and OID / UTCTime / GeneralizedTime / INTEGER / BIT STRING round-trip verification.

import arena, oid_time, codec, x509_corpus

var encMain: TlvEncoder
var encCanon: TlvEncoder
var arenaDer: TlvArena
var arenaBer: TlvArena
var berBuf: ByteBuf

proc hashArenaTree(src: openArray[uint8], a: var TlvArena, acc: uint64): uint64 =
  var h = mix64(acc, uint64(a.count))
  for i in 0 ..< a.count:
    let n = a.nodes[i]
    let meta = (uint64(n.tagClass) shl 56) or
               (uint64(n.constructed) shl 48) or
               (uint64(n.flags) shl 32) or
               uint64(n.tagNum)
    h = mix64(h, meta)
    h = mix64(h, (uint64(n.depth) shl 32) or uint64(n.valLen))
    if n.constructed == 0'u8:
      h = mix64(h, fnv64Slice(src, n.valOff, n.valLen))
      if n.tagClass == ClassUniversal and n.tagNum == TagOid:
        var oid: OidValue
        if decodeOidBytes(src, n.valOff, n.valLen, oid, true) == ErrOk:
          h = mix64(h, uint64(oid.count))
          for k in 0 ..< oid.count:
            h = mix64(h, oid.arcs[k])
      elif n.tagClass == ClassUniversal and n.tagNum == TagUtcTime:
        var t: Asn1Time
        if validateUtcTime(src, n.valOff, n.valLen, t, true) == ErrOk:
          h = mix64(h, uint64(t.year * 10000 + t.month * 100 + t.day))
      elif n.tagClass == ClassUniversal and n.tagNum == TagGeneralizedTime:
        var t: Asn1Time
        if validateGeneralizedTime(src, n.valOff, n.valLen, t, true) == ErrOk:
          h = mix64(h, uint64(t.year * 10000 + t.month * 100 + t.day))
  h

# Verify that strict DER rejects all 12 classes of ITU-T X.690 non-canonical/malformed TLV vectors
proc runAdversarialDerChecks(acc: var uint64): bool =
  var tmp: array[32, uint8]
  var rc: int32

  # 1. Non-minimal long-form length for length=2: 04 81 02 AA BB
  tmp[0] = 0x04; tmp[1] = 0x81; tmp[2] = 0x02; tmp[3] = 0xaa; tmp[4] = 0xbb
  rc = decodeAsn1(tmp, 5, arenaDer, true)
  if rc != ErrNonMinimalLength: return false
  acc = mix64(acc, uint64(rc) + 0x101'u64)

  # 2. Leading-zero long-form length: 04 82 00 02 AA BB
  tmp[0] = 0x04; tmp[1] = 0x82; tmp[2] = 0x00; tmp[3] = 0x02; tmp[4] = 0xaa; tmp[5] = 0xbb
  rc = decodeAsn1(tmp, 6, arenaDer, true)
  if rc != ErrNonMinimalLength: return false
  acc = mix64(acc, uint64(rc) + 0x102'u64)

  # 3. Indefinite-length SEQUENCE in strict DER: 30 80 05 00 00 00
  tmp[0] = 0x30; tmp[1] = 0x80; tmp[2] = 0x05; tmp[3] = 0x00; tmp[4] = 0x00; tmp[5] = 0x00
  rc = decodeAsn1(tmp, 6, arenaDer, true)
  if rc != ErrIndefiniteInDer: return false
  acc = mix64(acc, uint64(rc) + 0x103'u64)

  # 4. Non-minimal positive INTEGER (redundant leading 0x00): 02 02 00 42
  tmp[0] = 0x02; tmp[1] = 0x02; tmp[2] = 0x00; tmp[3] = 0x42
  rc = decodeAsn1(tmp, 4, arenaDer, true)
  if rc != ErrNonCanonicalInt: return false
  acc = mix64(acc, uint64(rc) + 0x104'u64)

  # 5. Non-minimal negative INTEGER (redundant leading 0xFF): 02 02 FF 80
  tmp[0] = 0x02; tmp[1] = 0x02; tmp[2] = 0xff; tmp[3] = 0x80
  rc = decodeAsn1(tmp, 4, arenaDer, true)
  if rc != ErrNonCanonicalInt: return false
  acc = mix64(acc, uint64(rc) + 0x105'u64)

  # 6. Non-canonical BOOLEAN (0x01 instead of 0xFF): 01 01 01
  tmp[0] = 0x01; tmp[1] = 0x01; tmp[2] = 0x01
  rc = decodeAsn1(tmp, 3, arenaDer, true)
  if rc != ErrNonCanonicalBool: return false
  acc = mix64(acc, uint64(rc) + 0x106'u64)

  # 7. BIT STRING with dirty unused trailing bits: 03 02 04 5F
  tmp[0] = 0x03; tmp[1] = 0x02; tmp[2] = 0x04; tmp[3] = 0x5f
  rc = decodeAsn1(tmp, 4, arenaDer, true)
  if rc != ErrBadBitString: return false
  acc = mix64(acc, uint64(rc) + 0x107'u64)

  # 8. Non-minimal high-tag-number (< 31 encoded in long form): 1F 05 00
  tmp[0] = 0x1f; tmp[1] = 0x05; tmp[2] = 0x00
  rc = decodeAsn1(tmp, 3, arenaDer, true)
  if rc != ErrNonMinimalTag: return false
  acc = mix64(acc, uint64(rc) + 0x108'u64)

  # 9. OID with non-minimal subidentifier (leading 0x80): 06 03 2A 80 01
  tmp[0] = 0x06; tmp[1] = 0x03; tmp[2] = 0x2a; tmp[3] = 0x80; tmp[4] = 0x01
  rc = decodeAsn1(tmp, 5, arenaDer, true)
  if rc != ErrBadOid: return false
  acc = mix64(acc, uint64(rc) + 0x109'u64)

  # 10. Invalid UTCTime (Feb 30): 17 0D "260230120000Z"
  tmp[0] = 0x17; tmp[1] = 13'u8
  const badTime: cstring = "260230120000Z"
  for i in 0 ..< 13: tmp[2 + i] = uint8(badTime[i])
  rc = decodeAsn1(tmp, 15, arenaDer, true)
  if rc != ErrBadTime: return false
  acc = mix64(acc, uint64(rc) + 0x10a'u64)

  # 11. Unsorted DER SET OF: 31 06 02 01 09 02 01 02
  tmp[0] = 0x31; tmp[1] = 0x06; tmp[2] = 0x02; tmp[3] = 0x01; tmp[4] = 0x09
  tmp[5] = 0x02; tmp[6] = 0x01; tmp[7] = 0x02
  rc = decodeAsn1(tmp, 8, arenaDer, true)
  if rc != ErrUnsortedSet: return false
  acc = mix64(acc, uint64(rc) + 0x10b'u64)

  # 12. Constructed OCTET STRING in strict DER: 24 03 04 01 41
  tmp[0] = 0x24; tmp[1] = 0x03; tmp[2] = 0x04; tmp[3] = 0x01; tmp[4] = 0x41
  rc = decodeAsn1(tmp, 5, arenaDer, true)
  if rc != ErrBadConstructed: return false
  acc = mix64(acc, uint64(rc) + 0x10c'u64)

  true

proc benchmark*(): uint64 {.exportc.} =
  var acc = 0x3c6ef372fe94f82b'u64
  var rng = 0x13572468ace01234'u64

  # Phase 1: Verify strict DER rejection of all 12 adversarial/non-canonical test vectors
  if not runAdversarialDerChecks(acc):
    return 0xDEAD0001'u64

  # Phase 2: Generate, encode, strictly decode, re-canonicalize, and verify byte-exact
  # round-trips across 24 X.509 v3 Certificates + 24 BER-to-DER canonicalizations
  for idx in 0 ..< 24:
    buildX509Certificate(encMain, idx, rng)
    if encMain.err != ErrOk or encMain.sp != 0:
      return 0xDEAD0002'u64 or uint64(idx)

    # Strict DER decode of emitted X.509 certificate
    let rcDer = decodeAsn1(encMain.buf.data, encMain.buf.len, arenaDer, strictDer = true)
    if rcDer != ErrOk:
      return 0xDEAD0003'u64 or (uint64(rcDer) shl 8) or uint64(idx)

    acc = mix64(acc, uint64(encMain.buf.len))
    acc = mix64(acc, fnv64Slice(encMain.buf.data, 0, encMain.buf.len))
    acc = hashArenaTree(encMain.buf.data, arenaDer, acc)

    # Re-encode through canonicalizer and assert bit-exact DER idempotence
    let rcRt = canonicalizeBerToDer(encMain.buf.data, encMain.buf.len, arenaBer, encCanon)
    if rcRt != ErrOk or encCanon.buf.len != encMain.buf.len:
      return 0xDEAD0004'u64 or uint64(idx)
    if not bytesEqual(encMain.buf.data, 0, encCanon.buf.data, 0, encMain.buf.len):
      return 0xDEAD0005'u64 or uint64(idx)

    # Phase 3: Non-canonical BER envelope -> verify DER rejects, BER accepts,
    # canonicalizer converts to canonical DER, and strict DER accepts the result!
    buildNonCanonicalBerEnvelope(berBuf, idx)
    let rcStrictReject = decodeAsn1(berBuf.data, berBuf.len, arenaDer, strictDer = true)
    if rcStrictReject == ErrOk:
      return 0xDEAD0006'u64 or uint64(idx)

    let rcCanon = canonicalizeBerToDer(berBuf.data, berBuf.len, arenaBer, encCanon)
    if rcCanon != ErrOk:
      return 0xDEAD0007'u64 or (uint64(rcCanon) shl 8) or uint64(idx)

    let rcPostDer = decodeAsn1(encCanon.buf.data, encCanon.buf.len, arenaDer, strictDer = true)
    if rcPostDer != ErrOk:
      return 0xDEAD0008'u64 or (uint64(rcPostDer) shl 8) or uint64(idx)

    acc = mix64(acc, uint64(rcStrictReject))
    acc = mix64(acc, uint64(encCanon.buf.len))
    acc = mix64(acc, fnv64Slice(encCanon.buf.data, 0, encCanon.buf.len))
    acc = hashArenaTree(encCanon.buf.data, arenaDer, acc)

  acc
