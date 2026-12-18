{.push checks: off.}

# Realistic X.509 v3 Certificate, CMS SignedData, and Adversarial BER/DER Test Vector Generator

import arena, oid_time, codec

proc makeOid*(arcs: openArray[uint64]): OidValue =
  var o: OidValue
  o.count = int32(arcs.len)
  for i in 0 ..< arcs.len:
    o.arcs[i] = arcs[i]
  o

proc nextRng(s: var uint64): uint64 {.inline.} =
  s += 0x9e3779b97f4a7c15'u64
  var z = s
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc fillPseudoRandom(dst: var openArray[uint8], n: int32, rng: var uint64) =
  var w = 0'u64
  for i in 0 ..< n:
    if (i and 7) == 0: w = nextRng(rng)
    dst[i] = uint8(w and 0xff'u64)
    w = w shr 8

proc encodeRdnAttr(enc: var TlvEncoder, oid: OidValue, tagNum: uint32, val: cstring) =
  enc.beginSet()
  enc.beginSequence()
  enc.encodeOid(oid)
  enc.encodeStringTag(tagNum, val)
  enc.endConstructed()
  enc.endConstructed()

var pubKeySpkiEnc: TlvEncoder
var extEnc: TlvEncoder

# Encode a full RFC 5280 X.509 v3 Certificate into `enc`
proc buildX509Certificate*(enc: var TlvEncoder, certIdx: int32, rng: var uint64) =
  let oidSha256Rsa = makeOid([1'u64, 2, 840, 113549, 1, 1, 11])
  let oidRsaEnc = makeOid([1'u64, 2, 840, 113549, 1, 1, 1])
  let oidEcdsaSha256 = makeOid([1'u64, 2, 840, 10045, 4, 3, 2])
  let oidCommonName = makeOid([2'u64, 5, 4, 3])
  let oidCountry = makeOid([2'u64, 5, 4, 6])
  let oidOrg = makeOid([2'u64, 5, 4, 10])
  let oidOrgUnit = makeOid([2'u64, 5, 4, 11])
  let oidBasicConstraints = makeOid([2'u64, 5, 29, 19])
  let oidKeyUsage = makeOid([2'u64, 5, 29, 15])
  let oidSubjAltName = makeOid([2'u64, 5, 29, 17])
  let oidAuthKeyId = makeOid([2'u64, 5, 29, 35])
  let oidExtKeyUsage = makeOid([2'u64, 5, 29, 37])
  let oidServerAuth = makeOid([1'u64, 3, 6, 1, 5, 5, 7, 3, 1])
  let oidClientAuth = makeOid([1'u64, 3, 6, 1, 5, 5, 7, 3, 2])
  let oidCustomUuid = makeOid([2'u64, 25, 194857291045'u64, uint64(certIdx + 1000)])

  var serialBytes: array[20, uint8]
  var rsaModulus: array[128, uint8] # 1024-bit RSA modulus
  var sigBytes: array[128, uint8]
  var keyIdBytes: array[20, uint8]

  fillPseudoRandom(serialBytes, 20, rng)
  serialBytes[0] = (serialBytes[0] and 0x7f'u8) or 0x01'u8
  fillPseudoRandom(rsaModulus, 128, rng)
  rsaModulus[0] = rsaModulus[0] or 0x80'u8
  rsaModulus[127] = rsaModulus[127] or 0x01'u8
  fillPseudoRandom(sigBytes, 128, rng)
  fillPseudoRandom(keyIdBytes, 20, rng)

  let useEcdsa = (certIdx and 1) != 0

  enc.reset()
  # Certificate ::= SEQUENCE
  enc.beginSequence()

  # TBSCertificate ::= SEQUENCE
  enc.beginSequence()

  # version [0] EXPLICIT INTEGER { v3(2) }
  enc.beginContextExplicit(0'u32)
  enc.encodeInt64(2'i64)
  enc.endConstructed()

  # serialNumber INTEGER (160-bit positive)
  enc.encodeBigUint(serialBytes, 20)

  # signature AlgorithmIdentifier
  enc.beginSequence()
  if useEcdsa:
    enc.encodeOid(oidEcdsaSha256)
  else:
    enc.encodeOid(oidSha256Rsa)
    enc.encodeNull()
  enc.endConstructed()

  # issuer Name ::= SEQUENCE OF RelativeDistinguishedName
  enc.beginSequence()
  encodeRdnAttr(enc, oidCountry, TagPrintableString, "US")
  encodeRdnAttr(enc, oidOrg, TagUtf8String, "Glorp Trust Authority")
  encodeRdnAttr(enc, oidCommonName, TagUtf8String, "Glorp Root CA G3")
  enc.endConstructed()

  # validity Validity ::= SEQUENCE { notBefore Time, notAfter Time }
  enc.beginSequence()
  let nb = Asn1Time(year: 2026, month: int32(1 + (certIdx mod 12)), day: int32(1 + (certIdx mod 28)),
                    hour: int32(certIdx mod 24), minute: 15, second: 30, isGeneralized: false)
  let na = Asn1Time(year: 2052 + (certIdx mod 10), month: 12, day: 31,
                    hour: 23, minute: 59, second: 59, isGeneralized: true)
  enc.encodeTime(nb)
  enc.encodeTime(na)
  enc.endConstructed()

  # subject Name (with multi-valued RDN SET to exercise DER SET sorting!)
  enc.beginSequence()
  encodeRdnAttr(enc, oidCountry, TagPrintableString, "DE")
  enc.beginSet()
  # Deliberately emit in reverse order so DER SET sorter reorders canonically
  enc.beginSequence()
  enc.encodeOid(oidOrgUnit)
  enc.encodeStringTag(TagUtf8String, "Wasm Runtime Verification")
  enc.endConstructed()
  enc.beginSequence()
  enc.encodeOid(oidOrg)
  enc.encodeStringTag(TagUtf8String, "WasmFYI Benchmarks")
  enc.endConstructed()
  enc.beginSequence()
  enc.encodeOid(oidCommonName)
  enc.encodeStringTag(TagUtf8String, "node.wasm.fyi")
  enc.endConstructed()
  enc.endConstructed() # end multi-valued RDN SET
  enc.endConstructed() # end subject Name

  # subjectPublicKeyInfo SEQUENCE
  enc.beginSequence()
  enc.beginSequence()
  enc.encodeOid(oidRsaEnc)
  enc.encodeNull()
  enc.endConstructed()
  # Encode RSAPublicKey inside BIT STRING
  pubKeySpkiEnc.reset()
  pubKeySpkiEnc.beginSequence()
  pubKeySpkiEnc.encodeBigUint(rsaModulus, 128)
  pubKeySpkiEnc.encodeInt64(65537'i64)
  pubKeySpkiEnc.endConstructed()
  enc.encodeBitString(pubKeySpkiEnc.buf.data, 0, pubKeySpkiEnc.buf.len, 0'u8)
  enc.endConstructed()

  # extensions [3] EXPLICIT SEQUENCE OF Extension
  enc.beginContextExplicit(3'u32)
  enc.beginSequence()

  # Extension 1: BasicConstraints (critical = TRUE, cA = (certIdx == 0), pathLen = 1)
  extEnc.reset()
  extEnc.beginSequence()
  extEnc.encodeBoolean((certIdx mod 4) == 0)
  if (certIdx mod 4) == 0:
    extEnc.encodeInt64(1'i64)
  extEnc.endConstructed()
  enc.beginSequence()
  enc.encodeOid(oidBasicConstraints)
  enc.encodeBoolean(true)
  enc.encodeOctetString(extEnc.buf.data, 0, extEnc.buf.len)
  enc.endConstructed()

  # Extension 2: KeyUsage BIT STRING with 5 unused trailing bits (tests BIT STRING padding!)
  var kuByte: array[2, uint8]
  kuByte[0] = 0xa0'u8 # digitalSignature | keyEncipherment
  kuByte[1] = 0x80'u8
  extEnc.reset()
  extEnc.encodeBitString(kuByte, 0, 2, 5'u8)
  enc.beginSequence()
  enc.encodeOid(oidKeyUsage)
  enc.encodeBoolean(true)
  enc.encodeOctetString(extEnc.buf.data, 0, extEnc.buf.len)
  enc.endConstructed()

  # Extension 3: SubjectAltName (dNSName [2] IMPLICIT IA5String + high-tag private extension)
  extEnc.reset()
  extEnc.beginSequence()
  var dns1: array[16, uint8]
  const dnsStr: cstring = "api.wasm.fyi"
  for i in 0 ..< dnsStr.len: dns1[i] = uint8(dnsStr[i])
  extEnc.encodeTaggedPrimitive(ClassContext, 2'u32, dns1, 0, int32(dnsStr.len))
  # High tag number (>= 31) test inside extension
  extEnc.encodeTaggedPrimitive(ClassContext, 42'u32, keyIdBytes, 0, 8)
  extEnc.endConstructed()
  enc.beginSequence()
  enc.encodeOid(oidSubjAltName)
  enc.encodeOctetString(extEnc.buf.data, 0, extEnc.buf.len)
  enc.endConstructed()

  # Extension 4: AuthorityKeyIdentifier
  extEnc.reset()
  extEnc.beginSequence()
  extEnc.encodeTaggedPrimitive(ClassContext, 0'u32, keyIdBytes, 0, 20)
  extEnc.endConstructed()
  enc.beginSequence()
  enc.encodeOid(oidAuthKeyId)
  enc.encodeOctetString(extEnc.buf.data, 0, extEnc.buf.len)
  enc.endConstructed()

  # Extension 5: ExtendedKeyUsage + large-arc UUID OID
  extEnc.reset()
  extEnc.beginSequence()
  extEnc.encodeOid(oidServerAuth)
  extEnc.encodeOid(oidClientAuth)
  extEnc.encodeOid(oidCustomUuid)
  extEnc.endConstructed()
  enc.beginSequence()
  enc.encodeOid(oidExtKeyUsage)
  enc.encodeOctetString(extEnc.buf.data, 0, extEnc.buf.len)
  enc.endConstructed()

  enc.endConstructed() # end Extensions SEQUENCE
  enc.endConstructed() # end [3] EXPLICIT
  enc.endConstructed() # end TBSCertificate

  # signatureAlgorithm AlgorithmIdentifier
  enc.beginSequence()
  if useEcdsa:
    enc.encodeOid(oidEcdsaSha256)
  else:
    enc.encodeOid(oidSha256Rsa)
    enc.encodeNull()
  enc.endConstructed()

  # signatureValue BIT STRING (1024-bit signature)
  enc.encodeBitString(sigBytes, 0, 128, 0'u8)

  enc.endConstructed() # end Certificate

# Build a non-canonical BER envelope (indefinite lengths, constructed OCTET STRING,
# non-minimal long-form length, non-canonical BOOLEAN 0x42, non-minimal INTEGER 0x00 0x05,
# dirty BIT STRING pad bits, unsorted SET OF) that BER accepts, DER rejects, and
# canonicalizeBerToDer transforms into valid strict DER!
proc buildNonCanonicalBerEnvelope*(dst: var ByteBuf, variant: int32) =
  dst.reset()
  # Outer SEQUENCE with indefinite length (0x30 0x80 ... 0x00 0x00)
  discard dst.pushByte(0x30'u8)
  discard dst.pushByte(0x80'u8)

  # 1. Non-canonical BOOLEAN (0x01 0x01 0x42 instead of 0xFF)
  discard dst.pushByte(0x01'u8)
  discard dst.pushByte(0x01'u8)
  discard dst.pushByte(uint8(0x21 + (variant and 0x3f)))

  # 2. INTEGER with non-minimal length (0x82 0x00 0x03) AND redundant leading 0x00 (0x00 0x00 0x42)
  discard dst.pushByte(0x02'u8)
  discard dst.pushByte(0x82'u8)
  discard dst.pushByte(0x00'u8)
  discard dst.pushByte(0x03'u8)
  discard dst.pushByte(0x00'u8)
  discard dst.pushByte(0x00'u8)
  discard dst.pushByte(uint8(0x30 + (variant and 0x3f)))

  # 3. Constructed BER OCTET STRING with indefinite length containing 3 chunks (0x24 0x80 ... 0x00 0x00)
  discard dst.pushByte(0x24'u8)
  discard dst.pushByte(0x80'u8)
  # Chunk 1 (length 4 with non-minimal 0x81 0x04)
  discard dst.pushByte(0x04'u8); discard dst.pushByte(0x81'u8); discard dst.pushByte(0x04'u8)
  discard dst.pushByte(0xde'u8); discard dst.pushByte(0xad'u8); discard dst.pushByte(0xbe'u8); discard dst.pushByte(0xef'u8)
  # Chunk 2
  discard dst.pushByte(0x04'u8); discard dst.pushByte(0x03'u8)
  discard dst.pushByte(0x41'u8); discard dst.pushByte(0x53'u8); discard dst.pushByte(0x4e'u8)
  # Chunk 3
  discard dst.pushByte(0x04'u8); discard dst.pushByte(0x02'u8)
  discard dst.pushByte(uint8(variant and 0xff)); discard dst.pushByte(0x31'u8)
  # EOC for constructed OCTET STRING
  discard dst.pushByte(0x00'u8); discard dst.pushByte(0x00'u8)

  # 4. BIT STRING with dirty unused trailing bits (unused=3, last byte 0xA7 has bottom 3 bits = 111)
  discard dst.pushByte(0x03'u8)
  discard dst.pushByte(0x03'u8)
  discard dst.pushByte(0x03'u8)
  discard dst.pushByte(0x55'u8)
  discard dst.pushByte(0xa7'u8)

  # 5. Unsorted SET OF integers (0x31 0x09: INT 99, INT 5, INT 42)
  discard dst.pushByte(0x31'u8)
  discard dst.pushByte(0x09'u8)
  discard dst.pushByte(0x02'u8); discard dst.pushByte(0x01'u8); discard dst.pushByte(0x63'u8)
  discard dst.pushByte(0x02'u8); discard dst.pushByte(0x01'u8); discard dst.pushByte(0x05'u8)
  discard dst.pushByte(0x02'u8); discard dst.pushByte(0x01'u8); discard dst.pushByte(0x2a'u8)

  # 6. Negative INTEGER with redundant 0xFF leading byte (0xFF 0xFF 0x80 -> canonical 0xFF 0x80? No: 0xFF 0x80 is -128 -> 0x80!)
  discard dst.pushByte(0x02'u8)
  discard dst.pushByte(0x03'u8)
  discard dst.pushByte(0xff'u8)
  discard dst.pushByte(0xff'u8)
  discard dst.pushByte(0x80'u8)

  # Outer EOC
  discard dst.pushByte(0x00'u8)
  discard dst.pushByte(0x00'u8)
