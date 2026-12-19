import http_parser

proc glorp_heap_reset() {.importc.}

proc fnv64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc pushAscii(dst: var seq[uint8], s: string) =
  for ch in s:
    dst.add(uint8(ord(ch)))

proc hashSlice(h: uint64, buf: openArray[uint8], sl: HttpSlice): uint64 =
  var res = fnv64(h, uint64(sl.len))
  if sl.len > 0:
    res = simd_http_fnv64(res, unsafeAddr buf[sl.off], sl.len)
  res

proc hashMessage(h: uint64, buf: openArray[uint8], msg: HttpMessage): uint64 =
  var res = fnv64(h, uint64(msg.minorVersion))
  res = fnv64(res, uint64(msg.statusCode))
  res = fnv64(res, uint64(msg.contentLength))
  res = fnv64(res, if msg.isChunked: 1'u64 else: 0'u64)
  res = hashSlice(res, buf, msg.methodSlice)
  res = hashSlice(res, buf, msg.pathSlice)
  res = hashSlice(res, buf, msg.reasonSlice)
  res = fnv64(res, uint64(msg.headers.len))
  for hdr in msg.headers:
    res = hashSlice(res, buf, hdr.name)
    res = hashSlice(res, buf, hdr.val)
  res

proc runHttpKAT(): uint64 =
  var msg: HttpMessage
  var buf: seq[uint8]

  # 1. Valid HTTP/1.1 request with long 16+ byte headers & OWS trimming
  buf.pushAscii("POST /v2/orders/checkout?currency=USD HTTP/1.1\r\n")
  buf.pushAscii("Host: api.gateway.internal:8443\r\n")
  buf.pushAscii("X-Request-Correlation-Id:   req-99887766554433221100   \r\n")
  buf.pushAscii("Content-Type: application/json; charset=utf-8\r\n")
  buf.pushAscii("Content-Length: 1024\r\n")
  buf.pushAscii("User-Agent: glorp-wasm-bench/2.0\r\n")
  buf.pushAscii("\r\n")

  let r1 = parseRequest(buf, msg)
  if r1.status != StatusOk or r1.consumed != int32(buf.len):
    return 0xDEAD0001'u64
  if msg.headers.len != 5 or msg.contentLength != 1024'i64:
    return 0xDEAD0002'u64

  # 2. Partial streaming request -> StatusPartial (-2)
  let rPart = parseRequest(buf.toOpenArray(0, buf.len - 5), msg)
  if rPart.status != StatusPartial:
    return 0xDEAD0003'u64

  # 3. Illegal space before ':' in header name -> StatusError (-1)
  var bad1: seq[uint8]
  bad1.pushAscii("GET / HTTP/1.1\r\nBad Header: foo\r\n\r\n")
  if parseRequest(bad1, msg).status != StatusError:
    return 0xDEAD0004'u64

  # 4. Illegal CTL (0x0B vertical tab) inside long header value -> StatusError (-1)
  var bad2: seq[uint8]
  bad2.pushAscii("GET / HTTP/1.1\r\nX-Long-Header-Name: 0123456789abcdef\x0b012345\r\n\r\n")
  if parseRequest(bad2, msg).status != StatusError:
    return 0xDEAD0005'u64

  # 5. Chunked response + body decoding with chunk extensions and trailer
  var resp: seq[uint8]
  resp.pushAscii("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nX-Backend-Node: edge-04\r\n\r\n")
  let hdrRes = parseResponse(resp, msg)
  if hdrRes.status != StatusOk or not msg.isChunked or msg.statusCode != 200:
    return 0xDEAD0006'u64

  var chunked: seq[uint8]
  chunked.pushAscii("5;ext=1\r\nhello\r\n7\r\n, world\r\n0\r\nX-Checksum: abc\r\n\r\n")
  var decoded: seq[uint8]
  let cRes = decodeChunked(chunked, decoded)
  if cRes.status != StatusOk or decoded.len != 12 or cRes.consumed != int32(chunked.len):
    return 0xDEAD0007'u64

  0'u64

proc buildRequestCorpus(idx: int): seq[uint8] =
  let methods = ["GET", "POST", "PUT", "DELETE"]
  let paths = [
    "/api/v2/accounts/ledger/entries?limit=50&cursor=abc123",
    "/graphql?operationName=FetchPortfolioSnapshot",
    "/internal/v1/telemetry/ingest/batch-0091",
    "/cdn/assets/wasm/v2/http11_pico_simd.wasm"
  ]
  let hosts = ["api.acme.internal", "edge-us-west.cloud.net", "ledger.core.svc", "cdn.wasm.fyi"]
  result = newSeqOfCap[uint8](512)
  result.pushAscii(methods[idx and 3])
  result.pushAscii(" ")
  result.pushAscii(paths[(idx shr 2) and 3])
  result.pushAscii(" HTTP/1.1\r\n")
  result.pushAscii("Host: ")
  result.pushAscii(hosts[(idx shr 1) and 3])
  result.pushAscii("\r\nAccept: application/json, text/plain;q=0.9\r\n")
  result.pushAscii("Authorization: Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.payload\r\n")
  result.pushAscii("X-Forwarded-For: 198.51.100.42, 203.0.113.19\r\n")
  result.pushAscii("X-Trace-Context-Span: 4bf92f3577b34da6a3ce929d0e0e4736\r\n")
  result.pushAscii("Content-Length: ")
  result.pushAscii($((idx * 137 + 64) and 4095))
  result.pushAscii("\r\nConnection: keep-alive\r\n\r\n")

proc buildChunkedResponseCorpus(idx: int): seq[uint8] =
  result = newSeqOfCap[uint8](512)
  result.pushAscii("HTTP/1.1 200 OK\r\n")
  result.pushAscii("Content-Type: application/x-ndjson\r\n")
  result.pushAscii("Transfer-Encoding: chunked\r\n")
  result.pushAscii("X-Cache-Status: HIT-EDGE-US-WEST-2\r\n")
  result.pushAscii("Strict-Transport-Security: max-age=31536000; includeSubDomains\r\n\r\n")
  result.pushAscii("18;seq=")
  result.pushAscii($(idx))
  result.pushAscii("\r\n{\"id\":100,\"status\":\"ok\"}\r\n")
  result.pushAscii("10\r\n0123456789abcdef\r\n")
  result.pushAscii("0\r\nX-Trailer-Status: verified\r\n\r\n")

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  let kat = runHttpKAT()
  if kat != 0'u64:
    return kat

  var h = 14695981039346656037'u64
  var msg: HttpMessage
  var decoded: seq[uint8]

  for i in 0 ..< 64:
    let req = buildRequestCorpus(i)
    let rr = parseRequest(req, msg)
    if rr.status != StatusOk:
      return 0xDEAD0010'u64
    h = fnv64(h, uint64(rr.consumed))
    h = hashMessage(h, req, msg)

    let resp = buildChunkedResponseCorpus(i)
    let rh = parseResponse(resp, msg)
    if rh.status != StatusOk or not msg.isChunked:
      return 0xDEAD0011'u64
    h = fnv64(h, uint64(rh.consumed))
    h = hashMessage(h, resp, msg)

    let cr = decodeChunked(resp.toOpenArray(int(rh.consumed), resp.len - 1), decoded)
    if cr.status != StatusOk:
      return 0xDEAD0012'u64
    h = fnv64(h, uint64(cr.consumed))
    h = simd_http_fnv64(h, unsafeAddr decoded[0], int32(decoded.len))

  h
