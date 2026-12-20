const HuffCodes*: array[257, uint32] = [
  0x1ff8'u32,0x7fffd8'u32,0xfffffe2'u32,0xfffffe3'u32,0xfffffe4'u32,0xfffffe5'u32,0xfffffe6'u32,0xfffffe7'u32,
  0xfffffe8'u32,0xffffea'u32,0x3ffffffc'u32,0xfffffe9'u32,0xfffffea'u32,0x3ffffffd'u32,0xfffffeb'u32,0xfffffec'u32,
  0xfffffed'u32,0xfffffee'u32,0xfffffef'u32,0xffffff0'u32,0xffffff1'u32,0xffffff2'u32,0x3ffffffe'u32,0xffffff3'u32,
  0xffffff4'u32,0xffffff5'u32,0xffffff6'u32,0xffffff7'u32,0xffffff8'u32,0xffffff9'u32,0xffffffa'u32,0xffffffb'u32,
  0x14'u32,0x3f8'u32,0x3f9'u32,0xffa'u32,0x1ff9'u32,0x15'u32,0xf8'u32,0x7fa'u32,
  0x3fa'u32,0x3fb'u32,0xf9'u32,0x7fb'u32,0xfa'u32,0x16'u32,0x17'u32,0x18'u32,
  0x0'u32,0x1'u32,0x2'u32,0x19'u32,0x1a'u32,0x1b'u32,0x1c'u32,0x1d'u32,
  0x1e'u32,0x1f'u32,0x5c'u32,0xfb'u32,0x7ffc'u32,0x20'u32,0xffb'u32,0x3fc'u32,
  0x1ffa'u32,0x21'u32,0x5d'u32,0x5e'u32,0x5f'u32,0x60'u32,0x61'u32,0x62'u32,
  0x63'u32,0x64'u32,0x65'u32,0x66'u32,0x67'u32,0x68'u32,0x69'u32,0x6a'u32,
  0x6b'u32,0x6c'u32,0x6d'u32,0x6e'u32,0x6f'u32,0x70'u32,0x71'u32,0x72'u32,
  0xfc'u32,0x73'u32,0xfd'u32,0x1ffb'u32,0x7fff0'u32,0x1ffc'u32,0x3ffc'u32,0x22'u32,
  0x7ffd'u32,0x3'u32,0x23'u32,0x4'u32,0x24'u32,0x5'u32,0x25'u32,0x26'u32,
  0x27'u32,0x6'u32,0x74'u32,0x75'u32,0x28'u32,0x29'u32,0x2a'u32,0x7'u32,
  0x2b'u32,0x76'u32,0x2c'u32,0x8'u32,0x9'u32,0x2d'u32,0x77'u32,0x78'u32,
  0x79'u32,0x7a'u32,0x7b'u32,0x7ffe'u32,0x7fc'u32,0x3ffd'u32,0x1ffd'u32,0xffffffc'u32,
  0xfffe6'u32,0x3fffd2'u32,0xfffe7'u32,0xfffe8'u32,0x3fffd3'u32,0x3fffd4'u32,0x3fffd5'u32,0x7fffd9'u32,
  0x3fffd6'u32,0x7fffda'u32,0x7fffdb'u32,0x7fffdc'u32,0x7fffdd'u32,0x7fffde'u32,0xffffeb'u32,0x7fffdf'u32,
  0xffffec'u32,0xffffed'u32,0x3fffd7'u32,0x7fffe0'u32,0xffffee'u32,0x7fffe1'u32,0x7fffe2'u32,0x7fffe3'u32,
  0x7fffe4'u32,0x1fffdc'u32,0x3fffd8'u32,0x7fffe5'u32,0x3fffd9'u32,0x7fffe6'u32,0x7fffe7'u32,0xffffef'u32,
  0x3fffda'u32,0x1fffdd'u32,0xfffe9'u32,0x3fffdb'u32,0x3fffdc'u32,0x7fffe8'u32,0x7fffe9'u32,0x1fffde'u32,
  0x7fffea'u32,0x3fffdd'u32,0x3fffde'u32,0xfffff0'u32,0x1fffdf'u32,0x3fffdf'u32,0x7fffeb'u32,0x7fffec'u32,
  0x1fffe0'u32,0x1fffe1'u32,0x3fffe0'u32,0x1fffe2'u32,0x7fffed'u32,0x3fffe1'u32,0x7fffee'u32,0x7fffef'u32,
  0xfffea'u32,0x3fffe2'u32,0x3fffe3'u32,0x3fffe4'u32,0x7ffff0'u32,0x3fffe5'u32,0x3fffe6'u32,0x7ffff1'u32,
  0x3ffffe0'u32,0x3ffffe1'u32,0xfffeb'u32,0x7fff1'u32,0x3fffe7'u32,0x7ffff2'u32,0x3fffe8'u32,0x1ffffec'u32,
  0x3ffffe2'u32,0x3ffffe3'u32,0x3ffffe4'u32,0x7ffffde'u32,0x7ffffdf'u32,0x3ffffe5'u32,0xfffff1'u32,0x1ffffed'u32,
  0x7fff2'u32,0x1fffe3'u32,0x3ffffe6'u32,0x7ffffe0'u32,0x7ffffe1'u32,0x3ffffe7'u32,0x7ffffe2'u32,0xfffff2'u32,
  0x1fffe4'u32,0x1fffe5'u32,0x3ffffe8'u32,0x3ffffe9'u32,0xffffffd'u32,0x7ffffe3'u32,0x7ffffe4'u32,0x7ffffe5'u32,
  0xfffec'u32,0xfffff3'u32,0xfffed'u32,0x1fffe6'u32,0x3fffe9'u32,0x1fffe7'u32,0x1fffe8'u32,0x7ffff3'u32,
  0x3fffea'u32,0x3fffeb'u32,0x1ffffee'u32,0x1ffffef'u32,0xfffff4'u32,0xfffff5'u32,0x3ffffea'u32,0x7ffff4'u32,
  0x3ffffeb'u32,0x7ffffe6'u32,0x3ffffec'u32,0x3ffffed'u32,0x7ffffe7'u32,0x7ffffe8'u32,0x7ffffe9'u32,0x7ffffea'u32,
  0x7ffffeb'u32,0xffffffe'u32,0x7ffffec'u32,0x7ffffed'u32,0x7ffffee'u32,0x7ffffef'u32,0x7fffff0'u32,0x3ffffee'u32,
  0x3fffffff'u32
]

const HuffLens*: array[257, uint8] = [
  13'u8,23'u8,28'u8,28'u8,28'u8,28'u8,28'u8,28'u8,28'u8,24'u8,30'u8,28'u8,28'u8,30'u8,28'u8,28'u8,
  28'u8,28'u8,28'u8,28'u8,28'u8,28'u8,30'u8,28'u8,28'u8,28'u8,28'u8,28'u8,28'u8,28'u32.uint8,28'u8,28'u8,
   6'u8,10'u8,10'u8,12'u8,13'u8, 6'u8, 8'u8,11'u8,10'u8,10'u8, 8'u8,11'u8, 8'u8, 6'u8, 6'u8, 6'u8,
   5'u8, 5'u8, 5'u8, 6'u8, 6'u8, 6'u8, 6'u8, 6'u8, 6'u8, 6'u8, 7'u8, 8'u8,15'u8, 6'u8,12'u8,10'u8,
  13'u8, 6'u8, 7'u8, 7'u8, 7'u8, 7'u8, 7'u8, 7'u8, 7'u8, 7'u8, 7'u8, 7'u8, 7'u8, 7'u8, 7'u8, 7'u8,
   7'u8, 7'u8, 7'u8, 7'u8, 7'u8, 7'u8, 7'u8, 7'u8, 8'u8, 7'u8, 8'u8,13'u8,19'u8,13'u8,14'u8, 6'u8,
  15'u8, 5'u8, 6'u8, 5'u8, 6'u8, 5'u8, 6'u8, 6'u8, 6'u8, 5'u8, 7'u8, 7'u8, 6'u8, 6'u8, 6'u8, 5'u8,
   6'u8, 7'u8, 6'u8, 5'u8, 5'u8, 6'u8, 7'u8, 7'u8, 7'u8, 7'u8, 7'u8,15'u8,11'u8,14'u8,13'u8,28'u8,
  20'u8,22'u8,20'u8,20'u8,22'u8,22'u8,22'u8,23'u8,22'u8,23'u8,23'u8,23'u8,23'u8,23'u8,24'u8,23'u8,
  24'u8,24'u8,22'u8,23'u8,24'u8,23'u8,23'u8,23'u8,23'u8,21'u8,22'u8,23'u8,22'u8,23'u8,23'u8,24'u8,
  22'u8,21'u8,20'u8,22'u8,22'u8,23'u8,23'u8,21'u8,23'u8,22'u8,22'u8,24'u8,21'u8,22'u8,23'u8,23'u8,
  21'u8,21'u8,22'u8,21'u8,23'u8,22'u8,23'u8,23'u8,20'u8,22'u8,22'u8,22'u8,23'u8,22'u8,22'u8,23'u8,
  26'u8,26'u8,20'u8,19'u8,22'u8,23'u8,22'u8,25'u8,26'u8,26'u8,26'u8,27'u8,27'u8,26'u8,24'u8,25'u8,
  19'u8,21'u8,26'u8,27'u8,27'u8,26'u8,27'u8,24'u8,21'u8,21'u8,26'u8,26'u8,28'u8,27'u8,27'u8,27'u8,
  20'u8,24'u8,20'u8,21'u8,22'u8,21'u8,21'u8,23'u8,22'u8,22'u8,25'u8,25'u8,24'u8,24'u8,26'u8,23'u8,
  26'u8,27'u8,26'u8,26'u8,27'u8,27'u8,27'u8,27'u8,27'u8,28'u8,27'u8,27'u8,27'u8,27'u8,27'u8,26'u8,
  30'u8
]

type HuffTrie* = object
  left*: array[514, int16]
  right*: array[514, int16]
  sym*: array[514, int16]
  numNodes*: int

proc initHuffTrie*(): HuffTrie =
  for i in 0 ..< 514:
    result.left[i] = -1
    result.right[i] = -1
    result.sym[i] = -1
  result.numNodes = 1
  for s in 0 ..< 257:
    let code = HuffCodes[s]
    let blen = int(HuffLens[s])
    var cur = 0
    for b in countdown(blen - 1, 0):
      let bit = (code shr b) and 1'u32
      if bit == 0'u32:
        if result.left[cur] < 0:
          result.left[cur] = int16(result.numNodes)
          inc result.numNodes
        cur = int(result.left[cur])
      else:
        if result.right[cur] < 0:
          result.right[cur] = int16(result.numNodes)
          inc result.numNodes
        cur = int(result.right[cur])
    result.sym[cur] = int16(s)

proc huffEncodedLen*(s: string): int =
  var bits = 0
  for ch in s:
    bits += int(HuffLens[ord(ch)])
  (bits + 7) shr 3

proc huffEncode*(s: string): seq[uint8] =
  result = newSeqOfCap[uint8](s.len)
  var acc = 0'u64
  var nbits = 0
  for ch in s:
    let idx = ord(ch)
    let c = HuffCodes[idx]
    let l = int(HuffLens[idx])
    acc = (acc shl l) or uint64(c)
    nbits += l
    while nbits >= 8:
      nbits -= 8
      result.add(uint8((acc shr nbits) and 0xFF'u64))
  if nbits > 0:
    let pad = 8 - nbits
    acc = (acc shl pad) or ((1'u64 shl pad) - 1'u64)
    result.add(uint8(acc and 0xFF'u64))

proc huffDecode*(t: HuffTrie; data: openArray[uint8]): (bool, string) =
  var cur = 0
  var curBits = 0
  var allOnes = true
  var outStr = newStringOfCap(data.len * 2)
  for bval in data:
    for b in countdown(7, 0):
      let bit = (bval shr b) and 1'u8
      if bit == 0'u8: allOnes = false
      inc curBits
      cur = if bit == 0'u8: int(t.left[cur]) else: int(t.right[cur])
      if cur < 0: return (false, "")
      let s = t.sym[cur]
      if s >= 0:
        if s == 256: return (false, "")
        outStr.add(chr(int(s)))
        cur = 0
        curBits = 0
        allOnes = true
  if curBits > 0 and (curBits > 7 or not allOnes):
    return (false, "")
  (true, outStr)

type StaticEntry* = tuple[name: string, val: string]

const QpackStaticTable*: array[99, StaticEntry] = [
  (":authority", ""),
  (":path", "/"),
  ("age", "0"),
  ("content-disposition", ""),
  ("content-length", "0"),
  ("cookie", ""),
  ("date", ""),
  ("etag", ""),
  ("if-modified-since", ""),
  ("if-none-match", ""),
  ("last-modified", ""),
  ("link", ""),
  ("location", ""),
  ("referer", ""),
  ("set-cookie", ""),
  (":method", "CONNECT"),
  (":method", "DELETE"),
  (":method", "GET"),
  (":method", "HEAD"),
  (":method", "OPTIONS"),
  (":method", "POST"),
  (":method", "PUT"),
  (":scheme", "http"),
  (":scheme", "https"),
  (":status", "103"),
  (":status", "200"),
  (":status", "304"),
  (":status", "404"),
  (":status", "503"),
  ("accept", "*/*"),
  ("accept", "application/dns-message"),
  ("accept-encoding", "gzip, deflate, br"),
  ("accept-ranges", "bytes"),
  ("access-control-allow-headers", "cache-control"),
  ("access-control-allow-headers", "content-type"),
  ("access-control-allow-origin", "*"),
  ("cache-control", "max-age=0"),
  ("cache-control", "max-age=2592000"),
  ("cache-control", "max-age=604800"),
  ("cache-control", "no-cache"),
  ("cache-control", "no-store"),
  ("cache-control", "public, max-age=31536000"),
  ("content-encoding", "br"),
  ("content-encoding", "gzip"),
  ("content-type", "application/dns-message"),
  ("content-type", "application/javascript"),
  ("content-type", "application/json"),
  ("content-type", "application/x-www-form-urlencoded"),
  ("content-type", "image/gif"),
  ("content-type", "image/jpeg"),
  ("content-type", "image/png"),
  ("content-type", "text/css"),
  ("content-type", "text/html; charset=utf-8"),
  ("content-type", "text/plain"),
  ("content-type", "text/plain;charset=utf-8"),
  ("range", "bytes=0-"),
  ("strict-transport-security", "max-age=31536000"),
  ("strict-transport-security", "max-age=31536000; includesubdomains"),
  ("strict-transport-security", "max-age=31536000; includesubdomains; preload"),
  ("vary", "accept-encoding"),
  ("vary", "origin"),
  ("x-content-type-options", "nosniff"),
  ("x-xss-protection", "1; mode=block"),
  (":status", "100"),
  (":status", "204"),
  (":status", "206"),
  (":status", "302"),
  (":status", "400"),
  (":status", "403"),
  (":status", "421"),
  (":status", "425"),
  (":status", "500"),
  ("accept-language", ""),
  ("access-control-allow-credentials", "FALSE"),
  ("access-control-allow-credentials", "TRUE"),
  ("access-control-allow-headers", "*"),
  ("access-control-allow-methods", "get"),
  ("access-control-allow-methods", "get, post, options"),
  ("access-control-allow-methods", "options"),
  ("access-control-expose-headers", "content-length"),
  ("access-control-request-headers", "content-type"),
  ("access-control-request-method", "get"),
  ("access-control-request-method", "post"),
  ("alt-svc", "clear"),
  ("authorization", ""),
  ("content-security-policy", "script-src 'none'; object-src 'none'; base-uri 'none'"),
  ("early-data", "1"),
  ("expect-ct", ""),
  ("forwarded", ""),
  ("if-range", ""),
  ("origin", ""),
  ("purpose", "prefetch"),
  ("server", ""),
  ("timing-allow-origin", "*"),
  ("upgrade-insecure-requests", "1"),
  ("user-agent", ""),
  ("x-forwarded-for", ""),
  ("x-frame-options", "deny"),
  ("x-frame-options", "sameorigin")
]
