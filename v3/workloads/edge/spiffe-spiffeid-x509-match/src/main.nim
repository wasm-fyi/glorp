import panicoverride
import spiffe_trie

proc glorpHeapReset() {.importc: "glorp_heap_reset", cdecl.}
proc xxh64(input: pointer, len: csize_t, seed: uint64): uint64 {.importc: "XXH64", cdecl.}

proc spiffeExnReset() {.importc: "spiffe_exn_reset", cdecl.}
proc spiffeExnCount(): int32 {.importc: "spiffe_exn_count", cdecl.}
proc spiffeValidateUri(p: ptr uint8, length: int32, outPtr: ptr int32): int32 {.importc: "spiffe_validate_uri", cdecl.}

var
  sanDerBuf: array[4096, uint8]
  parseOut: array[2, int32]

proc initTrustAndPolicies() =
  spiffeTrieReset()
  insertTrustDomain("prod.mesh.internal", 18, bsTrusted, 1'u16)
  insertTrustDomain("staging.mesh.internal", 21, bsTrusted, 2'u16)
  insertTrustDomain("payments.acme.org", 17, bsFederated, 3'u16)
  insertTrustDomain("eu-west.edge.net", 16, bsFederated, 4'u16)
  insertTrustDomain("revoked.legacy.net", 18, bsRevoked, 5'u16)

  # Policy rules
  addPolicyRule(1'u16, raAllow, 2'u8, "/ns/*/sa/envoy-proxy", 20, 100'u16)
  addPolicyRule(1'u16, raAllow, 1'u8, "/ns/payments/sa/ledger", 22, 120'u16)
  addPolicyRule(1'u16, raDeny,  1'u8, "/ns/kube-system", 15, 200'u16)
  addPolicyRule(2'u16, raAllow, 2'u8, "/ns/*/sa/canary-*", 17, 90'u16)
  addPolicyRule(3'u16, raAllow, 0'u8, "/workload/settlement-gw", 23, 150'u16)
  addPolicyRule(4'u16, raAllow, 1'u8, "/edge/worker", 12, 80'u16)
  addPolicyRule(0'u16, raDeny,  1'u8, "/ns/default/sa/debug", 20, 180'u16)

proc appendStr(buf: var array[4096, uint8], pos: var int32, s: cstring, n: int32) =
  var i: int32 = 0
  while i < n:
    buf[pos] = uint8(s[i])
    pos += 1
    i += 1

proc appendUint(buf: var array[4096, uint8], pos: var int32, v: uint32) =
  if v == 0'u32:
    buf[pos] = uint8('0')
    pos += 1
    return
  var tmp = v
  var digits: array[12, uint8]
  var d: int32 = 0
  while tmp > 0'u32:
    digits[d] = uint8(ord('0') + int(tmp mod 10'u32))
    tmp = tmp div 10'u32
    d += 1
  while d > 0:
    d -= 1
    buf[pos] = digits[d]
    pos += 1

# Build a synthetic X.509 SAN DER SEQUENCE (tag 0x30) with multiple 0x86 URI entries
proc buildSanDerBatch(batchIdx: int32): int32 =
  var pos: int32 = 4 # reserve 4 bytes for outer 0x30 SEQUENCE + 0x82 len16
  var k: int32 = 0
  while k < 16:
    let id = batchIdx * 16 + k
    let kind = id mod 12
    let uriStart = pos + 2 # 0x86 + 1-byte len
    pos = uriStart

    if kind == 0:
      appendStr(sanDerBuf, pos, "spiffe://prod.mesh.internal/ns/payments/sa/ledger-", 50)
      appendUint(sanDerBuf, pos, uint32(id))
    elif kind == 1:
      appendStr(sanDerBuf, pos, "spiffe://prod.mesh.internal/ns/edge-", 36)
      appendUint(sanDerBuf, pos, uint32(id mod 7))
      appendStr(sanDerBuf, pos, "/sa/envoy-proxy", 15)
    elif kind == 2:
      appendStr(sanDerBuf, pos, "spiffe://payments.acme.org/workload/settlement-gw", 49)
    elif kind == 3:
      appendStr(sanDerBuf, pos, "spiffe://eu-west.edge.net/edge/worker/pop-", 42)
      appendUint(sanDerBuf, pos, uint32(id mod 32))
    elif kind == 4:
      # Revoked trust domain
      appendStr(sanDerBuf, pos, "spiffe://revoked.legacy.net/ns/old/sa/cron", 42)
    elif kind == 5:
      # Explicit policy deny
      appendStr(sanDerBuf, pos, "spiffe://prod.mesh.internal/ns/kube-system/sa/coredns", 53)
    elif kind == 6:
      # Path traversal attack ("..") -> triggers Wasm 3.0 exception
      appendStr(sanDerBuf, pos, "spiffe://prod.mesh.internal/ns/payments/../kube-system/sa/admin", 63)
    elif kind == 7:
      # Empty segment ("//") -> triggers Wasm 3.0 exception
      appendStr(sanDerBuf, pos, "spiffe://prod.mesh.internal/ns//sa/envoy-proxy", 46)
    elif kind == 8:
      # Port smuggling -> triggers Wasm 3.0 exception
      appendStr(sanDerBuf, pos, "spiffe://prod.mesh.internal:8443/ns/payments/sa/ledger", 54)
    elif kind == 9:
      # Query/fragment smuggling -> triggers Wasm 3.0 exception
      appendStr(sanDerBuf, pos, "spiffe://prod.mesh.internal/ns/payments/sa/ledger?role=root", 59)
    elif kind == 10:
      # Uppercase scheme spoof -> triggers Wasm 3.0 exception
      appendStr(sanDerBuf, pos, "SPIFFE://prod.mesh.internal/ns/payments/sa/ledger", 49)
    else:
      # Unknown trust domain
      appendStr(sanDerBuf, pos, "spiffe://rogue.cluster.local/ns/default/sa/scanner", 50)

    let ulen = pos - uriStart
    sanDerBuf[uriStart - 2] = 0x86'u8 # GeneralName [6] uniformResourceIdentifier
    sanDerBuf[uriStart - 1] = uint8(ulen)
    k += 1

  let bodyLen = pos - 4
  sanDerBuf[0] = 0x30'u8 # SEQUENCE
  sanDerBuf[1] = 0x82'u8 # long-form 2-byte length
  sanDerBuf[2] = uint8((bodyLen shr 8) and 0xff)
  sanDerBuf[3] = uint8(bodyLen and 0xff)
  result = pos

proc benchmark*(): uint64 {.exportc, cdecl.} =
  glorpHeapReset()
  spiffeExnReset()
  initTrustAndPolicies()

  var acc: uint64 = 0x9e3779b97f4a7c15'u64
  var allowCnt: uint32 = 0'u32
  var denyCnt: uint32 = 0'u32
  var errCnt: uint32 = 0'u32
  var revokedCnt: uint32 = 0'u32

  var batch: int32 = 0
  while batch < 40:
    let totalLen = buildSanDerBatch(batch)
    if sanDerBuf[0] != 0x30'u8 or sanDerBuf[1] != 0x82'u8:
      return 0'u64
    let seqLen = (int32(sanDerBuf[2]) shl 8) or int32(sanDerBuf[3])
    var cursor: int32 = 4
    let seqEnd = 4 + seqLen
    if seqEnd > totalLen:
      return 0'u64

    while cursor + 2 <= seqEnd:
      let tag = sanDerBuf[cursor]
      let elen = int32(sanDerBuf[cursor + 1])
      cursor += 2
      if cursor + elen > seqEnd:
        break
      if tag == 0x86'u8:
        let st = spiffeValidateUri(addr sanDerBuf[cursor], elen, addr parseOut[0])
        if st < 0:
          errCnt += 1'u32
          acc = acc xor uint64(-st) * 0xbf58476d1ce4e5b9'u64
        else:
          let dlen = parseOut[0]
          let poff = parseOut[1]
          let td = lookupTrustDomain(addr sanDerBuf[cursor], 9, dlen)
          if td.state == bsRevoked:
            revokedCnt += 1'u32
            acc = acc xor uint64(td.bundleId) * 0x94d049bb133111eb'u64
          elif td.state == bsTrusted or td.state == bsFederated:
            let pathLen = elen - poff
            let pol = matchPolicy(td.bundleId, addr sanDerBuf[cursor], poff, pathLen)
            if pol.action == raAllow:
              allowCnt += 1'u32
              acc = xxh64(addr sanDerBuf[cursor], csize_t(elen), acc xor uint64(pol.ruleIdx + 1))
            else:
              denyCnt += 1'u32
              acc = acc xor (uint64(td.bundleId) shl 16) xor uint64(pol.ruleIdx + 100)
          else:
            denyCnt += 1'u32
            acc = xxh64(addr sanDerBuf[cursor], csize_t(9 + dlen), acc)
      cursor += elen
    batch += 1

  var summary: array[5, uint32]
  summary[0] = allowCnt
  summary[1] = denyCnt
  summary[2] = errCnt
  summary[3] = revokedCnt
  summary[4] = uint32(spiffeExnCount())
  result = xxh64(addr summary[0], csize_t(sizeof(summary)), acc)
