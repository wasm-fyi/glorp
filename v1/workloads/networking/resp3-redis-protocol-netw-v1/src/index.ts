import {
  fnv64U64,
  pAggCount,
  pAttrCount,
  pAttrDigest,
  pDepth,
  pErrorCount,
  pPushCount,
  pPushDigest,
  pReplyCount,
  pReplyDigest,
  pScalarCount,
  resp3Feed,
  resp3Reset,
} from "./resp3";

const WIRE_CAP: i32 = 131072;
const BUF_WIRE: usize = memory.data(WIRE_CAP);

let wPos: i32 = 0;

@inline
function wReset(): void {
  wPos = 0;
}

@inline
function putByte(b: u8): void {
  if (wPos < WIRE_CAP) {
    store<u8>(BUF_WIRE + <usize>wPos, b);
    wPos++;
  }
}

function putAscii(s: string): void {
  const n = s.length;
  const base = changetype<usize>(s);
  for (let i: i32 = 0; i < n; i++) {
    putByte(<u8>load<u16>(base + (<usize>i << 1)));
  }
}

@inline
function putCRLF(): void {
  putByte(0x0d);
  putByte(0x0a);
}

function putIntLine(prefix: u8, v: i64): void {
  putByte(prefix);
  if (v < 0) {
    putByte(0x2d);
    v = -v;
  }
  if (v == 0) {
    putByte(0x30);
  } else {
    let digits: i64 = 1;
    let tmp = v;
    while (tmp >= 10) {
      tmp /= 10;
      digits *= 10;
    }
    while (digits > 0) {
      const d = <u8>(v / digits);
      putByte(0x30 + d);
      v %= digits;
      digits /= 10;
    }
  }
  putCRLF();
}

function putBulk(s: string): void {
  putIntLine(0x24, <i64>s.length);
  putAscii(s);
  putCRLF();
}

function putVerbatim(fmt3: string, body: string): void {
  putIntLine(0x3d, <i64>(4 + body.length));
  putAscii(fmt3);
  putByte(0x3a);
  putAscii(body);
  putCRLF();
}

@inline
function xorshift64(s: u64): u64 {
  s ^= s << 13;
  s ^= s >>> 7;
  s ^= s << 17;
  return s;
}

function feedChunked(ptr: usize, total: i32, chunkSize: i32): bool {
  resp3Reset();
  let off: i32 = 0;
  while (off < total) {
    let take = chunkSize;
    if (off + take > total) take = total - off;
    if (!resp3Feed(ptr + <usize>off, take)) return false;
    off += take;
  }
  return pDepth == 0 && pErrorCount == 0;
}

function verifyKat(): u64 {
  wReset();
  putAscii("%4\r\n");
  putAscii("+meta\r\n");
  putAscii("|1\r\n+ttl\r\n:60\r\n");
  putAscii("~3\r\n+alpha\r\n+beta\r\n:42\r\n");
  putAscii("+doc\r\n");
  putVerbatim("mkd", "# RESP3\nhello");
  putAscii("+big\r\n");
  putAscii("(340282366920938463463374607431768211456\r\n");
  putAscii("+flags\r\n");
  putAscii("*4\r\n#t\r\n#f\r\n_\r\n,3.14159\r\n");

  putAscii(">3\r\n$7\r\nmessage\r\n$7\r\nupdates\r\n$4\r\nsync\r\n");
  putAscii("$?\r\n;5\r\nhello\r\n;6\r\n world\r\n;0\r\n");
  putAscii("*?\r\n:100\r\n,-inf\r\n$-1\r\n.\r\n");

  const len = wPos;

  if (!feedChunked(BUF_WIRE, len, len)) return 0xDEAD0001;
  if (pReplyCount != 3 || pPushCount != 1 || pAttrCount != 1 || pDepth != 0) {
    return 0xDEAD0002;
  }
  const refReply = pReplyDigest;
  const refPush = pPushDigest;
  const refAttr = pAttrDigest;

  for (let c: i32 = 0; c < 3; c++) {
    const cs: i32 = c == 0 ? 1 : (c == 1 ? 5 : 13);
    if (!feedChunked(BUF_WIRE, len, cs)) return 0xDEAD0003;
    if (pReplyDigest != refReply || pPushDigest != refPush || pAttrDigest != refAttr) {
      return 0xDEAD0004;
    }
  }

  return refReply ^ refPush ^ refAttr;
}

@inline
function pickKey(idx: i32): string {
  if (idx == 0) return "user:1001";
  if (idx == 1) return "session:az9";
  if (idx == 2) return "order:7742";
  return "cache:cfg";
}

@inline
function pickChan(idx: i32): string {
  if (idx == 0) return "events.tick";
  if (idx == 1) return "alerts.crit";
  if (idx == 2) return "metrics.cpu";
  return "audit.log";
}

export function benchmark(): u64 {
  const katHash = verifyKat();
  if ((katHash >>> 16) == 0xDEAD) return katHash;

  let h: u64 = 14695981039346656037;
  h = fnv64U64(h, katHash);

  wReset();
  let rng: u64 = 0x9E3779B97F4A7C15;

  for (let msg: i32 = 0; msg < 450; msg++) {
    rng = xorshift64(rng);
    const kind = <i32>(msg % 6);

    if (kind == 0) {
      putAscii("|1\r\n+latency_us\r\n");
      putIntLine(0x3a, <i64>(50 + (rng & 0xFF)));
      putAscii("%4\r\n");
      putBulk("key");
      putBulk(pickKey(msg & 3));
      putBulk("score");
      putAscii(",98.625\r\n");
      putBulk("active");
      putAscii((rng & 1) == 0 ? "#t\r\n" : "#f\r\n");
      putBulk("seq");
      putAscii("(18446744073709551616001\r\n");
    } else if (kind == 1) {
      putAscii(">3\r\n");
      putBulk("pubsub");
      putBulk(pickChan(msg & 3));
      putIntLine(0x3a, <i64>(1000 + msg));
    } else if (kind == 2) {
      putAscii("~3\r\n");
      putBulk("role:primary");
      putVerbatim("txt", "node-ok-ready");
      putIntLine(0x3a, <i64>(rng & 0xFFFF));
    } else if (kind == 3) {
      putAscii("$?\r\n;9\r\nchunk-one\r\n;9\r\nchunk-two\r\n;0\r\n");
    } else if (kind == 4) {
      putAscii("*4\r\n");
      putAscii("+OK\r\n");
      putAscii("-ERR busy\r\n");
      putAscii("$-1\r\n");
      putAscii("*2\r\n:10\r\n:20\r\n");
    } else {
      putAscii("*?\r\n");
      putAscii("!11\r\nSYNTAX fail\r\n");
      putAscii(",1.25e-3\r\n");
      putAscii(".\r\n");
    }
  }

  resp3Reset();
  let off: i32 = 0;
  const total = wPos;
  while (off < total) {
    rng = xorshift64(rng);
    let seg = 7 + <i32>(rng % 57);
    if (off + seg > total) seg = total - off;
    if (!resp3Feed(BUF_WIRE + <usize>off, seg)) {
      return 0xDEAD0010;
    }
    off += seg;
  }
  if (pDepth != 0 || pErrorCount != 0) {
    return 0xDEAD0011;
  }

  h = fnv64U64(h, pReplyDigest);
  h = fnv64U64(h, pPushDigest);
  h = fnv64U64(h, pAttrDigest);
  h = fnv64U64(h, <u64>pReplyCount);
  h = fnv64U64(h, <u64>pPushCount);
  h = fnv64U64(h, <u64>pAttrCount);
  h = fnv64U64(h, <u64>pScalarCount);
  h = fnv64U64(h, <u64>pAggCount);
  return h;
}
