// SIMD128 batched RFC 8484 DNS-over-HTTPS wire parser & normalizer

export const BATCH_SIZE: i32 = 64;
export const MAX_PKT_BYTES: i32 = 512;
export const WIRE_BUF_BYTES: i32 = BATCH_SIZE * MAX_PKT_BYTES; // 32 KiB

export const IN_WIRE_BUF: usize = memory.data(WIRE_BUF_BYTES);
export const OUT_WIRE_BUF: usize = memory.data(WIRE_BUF_BYTES);
export const BATCH_OFFSETS: usize = memory.data(BATCH_SIZE * 4);
export const BATCH_LENS: usize = memory.data(BATCH_SIZE * 4);
export const OUT_QNAME_LENS: usize = memory.data(BATCH_SIZE * 4);
export const OUT_STATUS: usize = memory.data(BATCH_SIZE * 4);
export const OUT_QTYPES: usize = memory.data(BATCH_SIZE * 2);
export const OUT_HASHES: usize = memory.data(BATCH_SIZE * 8);

const STATUS_OK: i32 = 0;
const STATUS_FORMERR: i32 = 1;
const STATUS_LOOPERR: i32 = 2;

@inline
function readBe16(ptr: usize): u16 {
  return ((<u16>load<u8>(ptr)) << 8) | (<u16>load<u8>(ptr + 1));
}

@inline
function writeBe16(ptr: usize, v: u16): void {
  store<u8>(ptr, <u8>(v >> 8));
  store<u8>(ptr + 1, <u8>(v & 0xFF));
}

// SIMD128 branchless ASCII lowercase fold over `len` bytes.
// Because valid RFC 1035 label lengths are 0..63 (< 'A' = 65),
// SIMD128 range-check ['A'..'Z'] preserves all label length octets untouched.
@inline
function simdLowercaseWire(dst: usize, src: usize, len: i32): void {
  const vecA = i8x16.splat(0x41); // 'A'
  const vecZ = i8x16.splat(0x5A); // 'Z'
  const vec32 = i8x16.splat(0x20);

  let i: i32 = 0;
  while (i + 16 <= len) {
    const v = v128.load(src + <usize>i);
    const geA = i8x16.ge_u(v, vecA);
    const leZ = i8x16.le_u(v, vecZ);
    const mask = v128.and(geA, leZ);
    const folded = i8x16.add(v, v128.and(mask, vec32));
    v128.store(dst + <usize>i, folded);
    i += 16;
  }

  while (i < len) {
    let ch = load<u8>(src + <usize>i);
    if (ch >= 0x41 && ch <= 0x5A) {
      ch = ch + 0x20;
    }
    store<u8>(dst + <usize>i, ch);
    i++;
  }
}

@inline
function fnv1a64Step(h: u64, v: u64): u64 {
  return (h ^ v) * 1099511628211;
}

// Parse & validate QNAME starting at `offset` inside packet [pkt, pkt + pktLen),
// following RFC 1035 compression pointers with loop guard, writing unfolded
// lowercase QNAME into `dstQname`, returning (qnameBytesWritten, nextOffsetAfterQname)
// packed as i64: (status << 48) | (nextOff << 24) | qnameLen.
function parseAndUnfoldQname(
  pkt: usize,
  pktLen: i32,
  startOff: i32,
  dstQname: usize
): i64 {
  let off: i32 = startOff;
  let outPos: i32 = 0;
  let nextOff: i32 = -1;
  let jumps: i32 = 0;
  let visitedMin: i32 = pktLen;

  while (true) {
    if (off >= pktLen) {
      return (<i64>STATUS_FORMERR) << 48;
    }
    const lenByte = <i32>load<u8>(pkt + <usize>off);
    const tag = lenByte & 0xC0;

    if (tag == 0xC0) {
      // RFC 1035 compression pointer
      if (off + 1 >= pktLen) {
        return (<i64>STATUS_FORMERR) << 48;
      }
      const ptrOff = ((lenByte & 0x3F) << 8) | (<i32>load<u8>(pkt + <usize>(off + 1)));
      if (ptrOff < 12 || ptrOff >= visitedMin) {
        return (<i64>STATUS_LOOPERR) << 48;
      }
      if (nextOff < 0) {
        nextOff = off + 2;
      }
      visitedMin = ptrOff;
      off = ptrOff;
      jumps++;
      if (jumps > 8) {
        return (<i64>STATUS_LOOPERR) << 48;
      }
      continue;
    }

    if (tag != 0) {
      // Reserved/EDNS extended label type (0x40 / 0x80) invalid in standard QNAME
      return (<i64>STATUS_FORMERR) << 48;
    }

    if (lenByte == 0) {
      if (outPos >= 255) {
        return (<i64>STATUS_FORMERR) << 48;
      }
      store<u8>(dstQname + <usize>outPos, 0);
      outPos++;
      if (nextOff < 0) {
        nextOff = off + 1;
      }
      break;
    }

    if (lenByte > 63 || off + 1 + lenByte >= pktLen || outPos + 1 + lenByte >= 255) {
      return (<i64>STATUS_FORMERR) << 48;
    }

    store<u8>(dstQname + <usize>outPos, <u8>lenByte);
    outPos++;
    // Copy label bytes (bulk-memory) — will be SIMD128-normalized in-place right after
    memory.copy(dstQname + <usize>outPos, pkt + <usize>(off + 1), <usize>lenByte);
    outPos += lenByte;
    off += 1 + lenByte;
  }

  return ((<i64>STATUS_OK) << 48) | ((<i64>nextOff) << 24) | (<i64>outPos);
}

// Process a batch of 64 RFC 8484 DoH wire queries:
// 1. Validate 12-byte DNS header, QDCOUNT >= 1, and optional EDNS0 OPT RR.
// 2. Unfold & validate QNAME labels, enforce RFC 8484 cache-key ID=0x0000.
// 3. Run SIMD128 ASCII lowercase normalization across canonical QNAME + wire.
// 4. Hash canonical normalized DNS wire queries for DoH cache lookup.
export function processDohBatch(count: i32): u64 {
  let batchHash: u64 = 14695981039346656037;

  for (let idx: i32 = 0; idx < count; idx++) {
    const inOff = load<i32>(BATCH_OFFSETS + (<usize>idx << 2));
    const pktLen = load<i32>(BATCH_LENS + (<usize>idx << 2));
    const inPkt = IN_WIRE_BUF + <usize>inOff;
    const outPkt = OUT_WIRE_BUF + <usize>inOff;

    if (pktLen < 12 || pktLen > MAX_PKT_BYTES) {
      store<i32>(OUT_STATUS + (<usize>idx << 2), STATUS_FORMERR);
      store<i32>(OUT_QNAME_LENS + (<usize>idx << 2), 0);
      store<u16>(OUT_QTYPES + (<usize>idx << 1), 0);
      store<u64>(OUT_HASHES + (<usize>idx << 3), 0);
      batchHash = fnv1a64Step(batchHash, <u64>(STATUS_FORMERR | (idx << 8)));
      continue;
    }

    // RFC 8484 §4.1: normalize 12-byte DNS header (zero ID for HTTP caching)
    memory.copy(outPkt, inPkt, 12);
    writeBe16(outPkt, 0x0000);

    const flags = readBe16(inPkt + 2);
    const qdcount = readBe16(inPkt + 4);
    const arcount = readBe16(inPkt + 10);

    // Must be standard query (QR=0) with at least 1 question
    if ((flags & 0x8000) != 0 || qdcount == 0) {
      store<i32>(OUT_STATUS + (<usize>idx << 2), STATUS_FORMERR);
      batchHash = fnv1a64Step(batchHash, <u64>(STATUS_FORMERR | (idx << 8)));
      continue;
    }

    const qRes = parseAndUnfoldQname(inPkt, pktLen, 12, outPkt + 12);
    const status = <i32>(qRes >> 48);
    if (status != STATUS_OK) {
      store<i32>(OUT_STATUS + (<usize>idx << 2), status);
      store<i32>(OUT_QNAME_LENS + (<usize>idx << 2), 0);
      batchHash = fnv1a64Step(batchHash, <u64>(status | (idx << 8)));
      continue;
    }

    const nextOff = <i32>((qRes >> 24) & 0xFFFFFF);
    const qnameLen = <i32>(qRes & 0xFFFFFF);

    if (nextOff + 4 > pktLen) {
      store<i32>(OUT_STATUS + (<usize>idx << 2), STATUS_FORMERR);
      batchHash = fnv1a64Step(batchHash, <u64>(STATUS_FORMERR | (idx << 8)));
      continue;
    }

    // SIMD128 normalize QNAME in-place in outPkt
    simdLowercaseWire(outPkt + 12, outPkt + 12, qnameLen);

    const qtype = readBe16(inPkt + <usize>nextOff);
    const qclass = readBe16(inPkt + <usize>(nextOff + 2));
    writeBe16(outPkt + 12 + <usize>qnameLen, qtype);
    writeBe16(outPkt + 12 + <usize>(qnameLen + 2), qclass);

    let outLen = 12 + qnameLen + 4;
    let ednsUdpSize: u16 = 512;
    let ednsFlags: u16 = 0;

    // Parse EDNS0 OPT pseudo-RR if present
    let cur = nextOff + 4;
    if (arcount > 0 && cur + 11 <= pktLen) {
      const optRoot = load<u8>(inPkt + <usize>cur);
      const optType = readBe16(inPkt + <usize>(cur + 1));
      if (optRoot == 0 && optType == 41) {
        ednsUdpSize = readBe16(inPkt + <usize>(cur + 3));
        ednsFlags = readBe16(inPkt + <usize>(cur + 7));
        const rdLen = <i32>readBe16(inPkt + <usize>(cur + 9));
        if (cur + 11 + rdLen <= pktLen && outLen + 11 + rdLen <= MAX_PKT_BYTES) {
          memory.copy(outPkt + <usize>outLen, inPkt + <usize>cur, <usize>(11 + rdLen));
          outLen += 11 + rdLen;
        }
      }
    }

    // Hash canonical DoH query wire bytes
    let qh: u64 = 14695981039346656037;
    for (let b: i32 = 0; b < outLen; b++) {
      qh = (qh ^ <u64>load<u8>(outPkt + <usize>b)) * 1099511628211;
    }
    qh = fnv1a64Step(qh, (<u64>ednsUdpSize << 16) | (<u64>ednsFlags));

    store<i32>(OUT_STATUS + (<usize>idx << 2), STATUS_OK);
    store<i32>(OUT_QNAME_LENS + (<usize>idx << 2), qnameLen);
    store<u16>(OUT_QTYPES + (<usize>idx << 1), qtype);
    store<u64>(OUT_HASHES + (<usize>idx << 3), qh);

    batchHash = fnv1a64Step(batchHash, qh);
    batchHash = fnv1a64Step(batchHash, (<u64>qtype << 16) | (<u64>qnameLen));
  }

  return batchHash;
}
