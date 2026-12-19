export const MAX_CHANNELS: i32 = 8;
export const MAX_CSEQ: i32 = 32;
export const RX_BUF_CAP: i32 = 16384;

const RX_BUF: usize = memory.data(RX_BUF_CAP);

// Interleaved channel table (8 entries x 32 bytes):
//  0: active (i32)
//  4: isRtcp (i32)
//  8: ssrc (u32)
// 12: lastSeq (i32)
// 16: pktCount (u32)
// 20: byteCount (u32)
// 24: lastTimestamp (u32)
// 28: jitterAcc (u32)
const CHAN_TAB: usize = memory.data(MAX_CHANNELS * 32);

// CSeq tracker (32 entries x 16 bytes):
//  0: cseq (i32)
//  4: statusCode (i32)
//  8: chStart (i32)
// 12: chEnd (i32)
const CSEQ_TAB: usize = memory.data(MAX_CSEQ * 16);

@inline
function fnv64(h: u64, v: u64): u64 {
  return (h ^ v) * 1099511628211;
}

@inline
function readBE16(p: usize): u16 {
  return (<u16>load<u8>(p) << 8) | <u16>load<u8>(p + 1);
}

@inline
function readBE32(p: usize): u32 {
  return (
    (<u32>load<u8>(p) << 24) |
    (<u32>load<u8>(p + 1) << 16) |
    (<u32>load<u8>(p + 2) << 8) |
    <u32>load<u8>(p + 3)
  );
}

@inline
function toLowerAscii(c: u8): u8 {
  return c >= 65 && c <= 90 ? c + 32 : c;
}

function asciiEqIgnoreCase(ptr: usize, len: i32, lit: string): bool {
  if (len != lit.length) return false;
  for (let i: i32 = 0; i < len; i++) {
    if (toLowerAscii(load<u8>(ptr + <usize>i)) != toLowerAscii(<u8>lit.charCodeAt(i))) {
      return false;
    }
  }
  return true;
}

function startsWithAscii(ptr: usize, len: i32, lit: string): bool {
  if (len < lit.length) return false;
  for (let i: i32 = 0; i < lit.length; i++) {
    if (load<u8>(ptr + <usize>i) != <u8>lit.charCodeAt(i)) return false;
  }
  return true;
}

function parseIntRange(ptr: usize, start: i32, end: i32): i32 {
  let i = start;
  while (i < end && (load<u8>(ptr + <usize>i) == 32 || load<u8>(ptr + <usize>i) == 9)) i++;
  let val: i32 = 0;
  let any: bool = false;
  while (i < end) {
    const c = load<u8>(ptr + <usize>i);
    if (c < 48 || c > 57) break;
    val = val * 10 + <i32>(c - 48);
    any = true;
    i++;
  }
  return any ? val : -1;
}

function findHeaderEnd(buf: usize, len: i32): i32 {
  // Find \r\n\r\n using SIMD128 scan for '\r' (0x0D)
  const vCr = i8x16.splat(0x0D);
  let i: i32 = 0;
  while (i + 16 <= len - 3) {
    const chunk = v128.load(buf + <usize>i);
    let mask = i8x16.bitmask(i8x16.eq(chunk, vCr));
    while (mask != 0) {
      const bit = ctz(mask);
      const pos = i + bit;
      if (
        pos + 3 < len &&
        load<u8>(buf + <usize>(pos + 1)) == 0x0A &&
        load<u8>(buf + <usize>(pos + 2)) == 0x0D &&
        load<u8>(buf + <usize>(pos + 3)) == 0x0A
      ) {
        return pos + 4;
      }
      mask &= mask - 1;
    }
    i += 16;
  }
  while (i + 3 < len) {
    if (
      load<u8>(buf + <usize>i) == 0x0D &&
      load<u8>(buf + <usize>(i + 1)) == 0x0A &&
      load<u8>(buf + <usize>(i + 2)) == 0x0D &&
      load<u8>(buf + <usize>(i + 3)) == 0x0A
    ) {
      return i + 4;
    }
    i++;
  }
  return -1;
}

export class RtspDemuxer {
  rxLen: i32 = 0;
  pendingBodyLen: i32 = 0;
  rtspMsgCount: i32 = 0;
  rtpPktCount: i32 = 0;
  rtcpPktCount: i32 = 0;
  sessionTimeout: i32 = 0;
  checksum: u64 = 14695981039346656037;

  reset(): void {
    this.rxLen = 0;
    this.pendingBodyLen = 0;
    this.rtspMsgCount = 0;
    this.rtpPktCount = 0;
    this.rtcpPktCount = 0;
    this.sessionTimeout = 60;
    this.checksum = 14695981039346656037;
    memory.fill(CHAN_TAB, 0, <usize>(MAX_CHANNELS * 32));
    memory.fill(CSEQ_TAB, 0, <usize>(MAX_CSEQ * 16));
  }

  private registerChannelPair(ch0: i32, ch1: i32): void {
    if (ch0 >= 0 && ch0 < MAX_CHANNELS) {
      const p0 = CHAN_TAB + <usize>(ch0 * 32);
      store<i32>(p0 + 0, 1);
      store<i32>(p0 + 4, 0); // RTP
      store<i32>(p0 + 12, -1);
    }
    if (ch1 >= 0 && ch1 < MAX_CHANNELS) {
      const p1 = CHAN_TAB + <usize>(ch1 * 32);
      store<i32>(p1 + 0, 1);
      store<i32>(p1 + 4, 1); // RTCP
      store<i32>(p1 + 12, -1);
    }
  }

  private parseRtspHeaders(hdrBuf: usize, hdrLen: i32): i32 {
    // Parse first line
    let lineEnd: i32 = 0;
    while (lineEnd < hdrLen && load<u8>(hdrBuf + <usize>lineEnd) != 0x0D) lineEnd++;

    let statusCode: i32 = 0;
    if (startsWithAscii(hdrBuf, lineEnd, "RTSP/2.0 ")) {
      statusCode = parseIntRange(hdrBuf, 9, lineEnd);
    }
    this.checksum = fnv64(this.checksum, <u64>(statusCode + 1));

    let pos = lineEnd + 2;
    let cseq: i32 = -1;
    let contentLen: i32 = 0;
    let ch0: i32 = -1;
    let ch1: i32 = -1;

    while (pos < hdrLen - 2) {
      let le = pos;
      while (le < hdrLen && load<u8>(hdrBuf + <usize>le) != 0x0D) le++;
      if (le == pos) break;

      // Find ':'
      let colon = pos;
      while (colon < le && load<u8>(hdrBuf + <usize>colon) != 58) colon++;
      if (colon < le) {
        const nameLen = colon - pos;
        let valStart = colon + 1;
        while (valStart < le && load<u8>(hdrBuf + <usize>valStart) == 32) valStart++;

        if (asciiEqIgnoreCase(hdrBuf + <usize>pos, nameLen, "cseq")) {
          cseq = parseIntRange(hdrBuf, valStart, le);
        } else if (asciiEqIgnoreCase(hdrBuf + <usize>pos, nameLen, "content-length")) {
          const cl = parseIntRange(hdrBuf, valStart, le);
          if (cl > 0) contentLen = cl;
        } else if (asciiEqIgnoreCase(hdrBuf + <usize>pos, nameLen, "session")) {
          // Look for timeout=N
          for (let k = valStart; k + 8 < le; k++) {
            if (startsWithAscii(hdrBuf + <usize>k, le - k, "timeout=")) {
              const t = parseIntRange(hdrBuf, k + 8, le);
              if (t > 0) this.sessionTimeout = t;
            }
          }
        } else if (asciiEqIgnoreCase(hdrBuf + <usize>pos, nameLen, "transport")) {
          // Look for interleaved=A-B
          for (let k = valStart; k + 12 < le; k++) {
            if (startsWithAscii(hdrBuf + <usize>k, le - k, "interleaved=")) {
              let p = k + 12;
              ch0 = parseIntRange(hdrBuf, p, le);
              while (p < le && load<u8>(hdrBuf + <usize>p) != 45) p++;
              if (p + 1 < le) {
                ch1 = parseIntRange(hdrBuf, p + 1, le);
              }
              this.registerChannelPair(ch0, ch1);
            }
          }
        }
      }
      pos = le + 2;
    }

    if (cseq >= 0) {
      const slot = cseq & (MAX_CSEQ - 1);
      const cp = CSEQ_TAB + <usize>(slot * 16);
      store<i32>(cp + 0, cseq);
      store<i32>(cp + 4, statusCode);
      store<i32>(cp + 8, ch0);
      store<i32>(cp + 12, ch1);
      this.checksum = fnv64(this.checksum, <u64>((cseq << 16) ^ (statusCode & 0xFFFF)));
    }
    this.rtspMsgCount++;
    return contentLen;
  }

  private processRtpFrame(ch: i32, payload: usize, len: i32): void {
    if (len < 12) return;
    const b0 = load<u8>(payload);
    const version = b0 >> 6;
    if (version != 2) return;
    const hasPad = (b0 & 0x20) != 0;
    const hasExt = (b0 & 0x10) != 0;
    const cc = <i32>(b0 & 0x0F);

    const b1 = load<u8>(payload + 1);
    const marker = (b1 >> 7) & 1;
    const pt = <i32>(b1 & 0x7F);
    const seq = <i32>readBE16(payload + 2);
    const ts = readBE32(payload + 4);
    const ssrc = readBE32(payload + 8);

    let off: i32 = 12 + cc * 4;
    if (off > len) return;
    if (hasExt) {
      if (off + 4 > len) return;
      const extWords = <i32>readBE16(payload + <usize>(off + 2));
      off += 4 + extWords * 4;
      if (off > len) return;
    }

    let dataEnd = len;
    if (hasPad && dataEnd > off) {
      const padLen = <i32>load<u8>(payload + <usize>(dataEnd - 1));
      if (padLen > 0 && dataEnd - padLen >= off) {
        dataEnd -= padLen;
      }
    }

    const cp = CHAN_TAB + <usize>(ch * 32);
    const lastSeq = load<i32>(cp + 12);
    const prevTs = load<u32>(cp + 24);
    let seqDelta: i32 = 0;
    if (lastSeq >= 0) {
      seqDelta = (seq - lastSeq) & 0xFFFF;
    }
    const tsDelta: u32 = ts >= prevTs ? ts - prevTs : prevTs - ts;
    const jitter = (load<u32>(cp + 28) * 15 + tsDelta) >> 4;

    store<i32>(cp + 0, 1);
    store<u32>(cp + 8, ssrc);
    store<i32>(cp + 12, seq);
    store<u32>(cp + 16, load<u32>(cp + 16) + 1);
    store<u32>(cp + 20, load<u32>(cp + 20) + <u32>(dataEnd - off));
    store<u32>(cp + 24, ts);
    store<u32>(cp + 28, jitter);

    this.rtpPktCount++;
    this.checksum = fnv64(this.checksum, <u64>((ch << 24) | (pt << 16) | seq));
    this.checksum = fnv64(this.checksum, (<u64>ssrc << 32) | <u64>ts);
    this.checksum = fnv64(this.checksum, <u64>((marker << 16) | seqDelta));
    for (let i = off; i < dataEnd; i += 4) {
      this.checksum = fnv64(this.checksum, <u64>load<u8>(payload + <usize>i));
    }
  }

  private processRtcpFrame(ch: i32, payload: usize, len: i32): void {
    let pos: i32 = 0;
    while (pos + 4 <= len) {
      const b0 = load<u8>(payload + <usize>pos);
      if ((b0 >> 6) != 2) break;
      const rc = <i32>(b0 & 0x1F);
      const pt = <i32>load<u8>(payload + <usize>(pos + 1));
      const words = <i32>readBE16(payload + <usize>(pos + 2));
      const pktLen = (words + 1) * 4;
      if (pos + pktLen > len) break;

      if (pt == 200 && pktLen >= 28) {
        // Sender Report (SR)
        const ssrc = readBE32(payload + <usize>(pos + 4));
        const rtpTs = readBE32(payload + <usize>(pos + 16));
        const pktCnt = readBE32(payload + <usize>(pos + 20));
        const octCnt = readBE32(payload + <usize>(pos + 24));
        this.checksum = fnv64(this.checksum, (<u64>ssrc << 32) | <u64>rtpTs);
        this.checksum = fnv64(this.checksum, (<u64>pktCnt << 32) | <u64>octCnt);
      } else if (pt == 201 && pktLen >= 8) {
        // Receiver Report (RR)
        const ssrc = readBE32(payload + <usize>(pos + 4));
        this.checksum = fnv64(this.checksum, <u64>ssrc ^ <u64>rc);
      }

      const cp = CHAN_TAB + <usize>(ch * 32);
      store<u32>(cp + 16, load<u32>(cp + 16) + 1);
      store<u32>(cp + 20, load<u32>(cp + 20) + <u32>pktLen);
      this.rtcpPktCount++;
      this.checksum = fnv64(this.checksum, <u64>((ch << 16) | (pt << 8) | rc));
      pos += pktLen;
    }
  }

  feedChunk(chunkPtr: usize, chunkLen: i32): bool {
    if (this.rxLen + chunkLen > RX_BUF_CAP) return false;
    memory.copy(RX_BUF + <usize>this.rxLen, chunkPtr, <usize>chunkLen);
    this.rxLen += chunkLen;

    let cursor: i32 = 0;
    while (cursor < this.rxLen) {
      if (this.pendingBodyLen > 0) {
        const avail = this.rxLen - cursor;
        const take = avail < this.pendingBodyLen ? avail : this.pendingBodyLen;
        for (let i: i32 = 0; i < take; i++) {
          this.checksum = fnv64(this.checksum, <u64>load<u8>(RX_BUF + <usize>(cursor + i)));
        }
        cursor += take;
        this.pendingBodyLen -= take;
        continue;
      }

      const first = load<u8>(RX_BUF + <usize>cursor);
      if (first == 0x24) {
        // '$' Interleaved binary frame: '$' + 1B channel + 2B BE length
        if (this.rxLen - cursor < 4) break;
        const ch = <i32>load<u8>(RX_BUF + <usize>(cursor + 1));
        const frameLen = <i32>readBE16(RX_BUF + <usize>(cursor + 2));
        if (this.rxLen - cursor < 4 + frameLen) break;

        const payloadPtr = RX_BUF + <usize>(cursor + 4);
        if (ch < MAX_CHANNELS) {
          const isRtcp = load<i32>(CHAN_TAB + <usize>(ch * 32 + 4)) != 0 || (ch & 1) == 1;
          if (isRtcp) {
            this.processRtcpFrame(ch, payloadPtr, frameLen);
          } else {
            this.processRtpFrame(ch, payloadPtr, frameLen);
          }
        }
        cursor += 4 + frameLen;
      } else {
        const hdrLen = findHeaderEnd(RX_BUF + <usize>cursor, this.rxLen - cursor);
        if (hdrLen < 0) break;
        this.pendingBodyLen = this.parseRtspHeaders(RX_BUF + <usize>cursor, hdrLen);
        cursor += hdrLen;
      }
    }

    if (cursor > 0) {
      const rem = this.rxLen - cursor;
      if (rem > 0) {
        memory.copy(RX_BUF, RX_BUF + <usize>cursor, <usize>rem);
      }
      this.rxLen = rem;
    }
    return true;
  }

  getChannelPkts(ch: i32): u32 {
    return load<u32>(CHAN_TAB + <usize>(ch * 32 + 16));
  }
}
