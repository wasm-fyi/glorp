// gRPC-Web 5-byte length-prefixed ring buffer -> HTTP/2 DATA & HEADERS(trailers) transcoder

export const H2_TYPE_DATA: u8 = 0x00;
export const H2_TYPE_HEADERS: u8 = 0x01;
export const H2_FLAG_END_STREAM: u8 = 0x01;
export const H2_FLAG_END_HEADERS: u8 = 0x04;

export const GRPC_FLAG_COMPRESSED: u8 = 0x01;
export const GRPC_FLAG_TRAILER: u8 = 0x80;

const RING_CAP: i32 = 16384;
const RING_MASK: i32 = RING_CAP - 1;
const ringBuf: usize = memory.data(16384);
const hpackScratch: usize = memory.data(4096);

export class GrpcWebToH2Transcoder {
  ringHead: i32 = 0;
  ringTail: i32 = 0;
  ringCount: i32 = 0;

  state: i32 = 0; // 0=need 5-byte prefix, 1=need payload
  curFlags: u8 = 0;
  curLen: i32 = 0;
  streamId: u32 = 1;
  dataFrames: i32 = 0;
  trailerFrames: i32 = 0;
  trailerKVCount: i32 = 0;
  grpcStatus: i32 = -1;
  error: bool = false;

  reset(streamId: u32): void {
    this.ringHead = 0;
    this.ringTail = 0;
    this.ringCount = 0;
    this.state = 0;
    this.curFlags = 0;
    this.curLen = 0;
    this.streamId = streamId;
    this.dataFrames = 0;
    this.trailerFrames = 0;
    this.trailerKVCount = 0;
    this.grpcStatus = -1;
    this.error = false;
  }

  pushRing(ptr: usize, len: i32): void {
    for (let i = 0; i < len; i++) {
      if (this.ringCount >= RING_CAP) {
        this.error = true;
        return;
      }
      store<u8>(ringBuf + <usize>this.ringTail, load<u8>(ptr + <usize>i));
      this.ringTail = (this.ringTail + 1) & RING_MASK;
      this.ringCount++;
    }
  }

  popByte(): u8 {
    const b = load<u8>(ringBuf + <usize>this.ringHead);
    this.ringHead = (this.ringHead + 1) & RING_MASK;
    this.ringCount--;
    return b;
  }

  emitH2Header(outPtr: usize, outPos: i32, payloadLen: i32, fType: u8, flags: u8): i32 {
    store<u8>(outPtr + <usize>(outPos + 0), <u8>((payloadLen >> 16) & 0xFF));
    store<u8>(outPtr + <usize>(outPos + 1), <u8>((payloadLen >> 8) & 0xFF));
    store<u8>(outPtr + <usize>(outPos + 2), <u8>(payloadLen & 0xFF));
    store<u8>(outPtr + <usize>(outPos + 3), fType);
    store<u8>(outPtr + <usize>(outPos + 4), flags);
    store<u8>(outPtr + <usize>(outPos + 5), <u8>((this.streamId >> 24) & 0x7F));
    store<u8>(outPtr + <usize>(outPos + 6), <u8>((this.streamId >> 16) & 0xFF));
    store<u8>(outPtr + <usize>(outPos + 7), <u8>((this.streamId >> 8) & 0xFF));
    store<u8>(outPtr + <usize>(outPos + 8), <u8>(this.streamId & 0xFF));
    return outPos + 9;
  }

  // Encode CRLF HTTP/1.1 trailer block into HPACK literal-header-without-indexing (no Huffman)
  encodeTrailersToHpack(rawLen: i32, outPtr: usize): i32 {
    let i = 0;
    let o = 0;
    while (i < rawLen) {
      // Skip leading CR/LF
      while (i < rawLen) {
        const c = load<u8>(hpackScratch + <usize>i);
        if (c == 13 || c == 10) i++;
        else break;
      }
      if (i >= rawLen) break;
      const lineStart = i;
      while (i < rawLen && load<u8>(hpackScratch + <usize>i) != 10 && load<u8>(hpackScratch + <usize>i) != 13) i++;
      const lineEnd = i;

      // Split on ':'
      let colon = -1;
      for (let k = lineStart; k < lineEnd; k++) {
        if (load<u8>(hpackScratch + <usize>k) == 58) { colon = k; break; }
      }
      if (colon <= lineStart) continue;

      let kLen = colon - lineStart;
      let vStart = colon + 1;
      while (vStart < lineEnd && (load<u8>(hpackScratch + <usize>vStart) == 32 || load<u8>(hpackScratch + <usize>vStart) == 9)) vStart++;
      let vEnd = lineEnd;
      while (vEnd > vStart && (load<u8>(hpackScratch + <usize>(vEnd - 1)) == 32 || load<u8>(hpackScratch + <usize>(vEnd - 1)) == 9)) vEnd--;
      const vLen = vEnd - vStart;

      // Track grpc-status integer
      if (kLen == 11 && load<u8>(hpackScratch + <usize>lineStart) == 103 && load<u8>(hpackScratch + <usize>(lineStart + 5)) == 115) {
        let st = 0;
        for (let k = vStart; k < vEnd; k++) {
          const d = load<u8>(hpackScratch + <usize>k);
          if (d >= 48 && d <= 57) st = st * 10 + <i32>(d - 48);
        }
        this.grpcStatus = st;
      }

      // HPACK Literal Header Field without Indexing - New Name (0x00, 7-bit len, lowercased name, 7-bit len, val)
      store<u8>(outPtr + <usize>(o++), 0x00);
      store<u8>(outPtr + <usize>(o++), <u8>(kLen & 0x7F));
      for (let k = 0; k < kLen; k++) {
        let ch = load<u8>(hpackScratch + <usize>(lineStart + k));
        if (ch >= 65 && ch <= 90) ch += 32;
        store<u8>(outPtr + <usize>(o++), ch);
      }
      store<u8>(outPtr + <usize>(o++), <u8>(vLen & 0x7F));
      memory.copy(outPtr + <usize>o, hpackScratch + <usize>vStart, <usize>vLen);
      o += vLen;
      this.trailerKVCount++;
    }
    return o;
  }

  drainToHttp2(outPtr: usize, outCap: i32): i32 {
    let outPos = 0;
    while (true) {
      if (this.state == 0) {
        if (this.ringCount < 5) break;
        this.curFlags = this.popByte();
        const b0 = <i32>this.popByte();
        const b1 = <i32>this.popByte();
        const b2 = <i32>this.popByte();
        const b3 = <i32>this.popByte();
        this.curLen = (b0 << 24) | (b1 << 16) | (b2 << 8) | b3;
        if (this.curLen < 0 || this.curLen > 8192) {
          this.error = true;
          break;
        }
        this.state = 1;
      }

      if (this.state == 1) {
        if (this.ringCount < this.curLen) break;
        if ((this.curFlags & GRPC_FLAG_TRAILER) != 0) {
          // Read trailer bytes into hpackScratch
          for (let k = 0; k < this.curLen; k++) {
            store<u8>(hpackScratch + <usize>k, this.popByte());
          }
          if (outPos + 9 + this.curLen + 64 <= outCap) {
            const hpackLen = this.encodeTrailersToHpack(this.curLen, outPtr + <usize>(outPos + 9));
            outPos = this.emitH2Header(
              outPtr,
              outPos,
              hpackLen,
              H2_TYPE_HEADERS,
              H2_FLAG_END_STREAM | H2_FLAG_END_HEADERS
            );
            outPos += hpackLen;
            this.trailerFrames++;
          }
        } else {
          // HTTP/2 DATA frame carrying 5-byte gRPC prefix + message payload
          const framePayload = 5 + this.curLen;
          if (outPos + 9 + framePayload <= outCap) {
            outPos = this.emitH2Header(outPtr, outPos, framePayload, H2_TYPE_DATA, 0);
            store<u8>(outPtr + <usize>(outPos + 0), this.curFlags);
            store<u8>(outPtr + <usize>(outPos + 1), <u8>((this.curLen >> 24) & 0xFF));
            store<u8>(outPtr + <usize>(outPos + 2), <u8>((this.curLen >> 16) & 0xFF));
            store<u8>(outPtr + <usize>(outPos + 3), <u8>((this.curLen >> 8) & 0xFF));
            store<u8>(outPtr + <usize>(outPos + 4), <u8>(this.curLen & 0xFF));
            outPos += 5;
            for (let k = 0; k < this.curLen; k++) {
              store<u8>(outPtr + <usize>(outPos++), this.popByte());
            }
            this.dataFrames++;
          } else {
            for (let k = 0; k < this.curLen; k++) this.popByte();
          }
        }
        this.state = 0;
      }
    }
    return outPos;
  }
}

// Reverse transcoder: HTTP/2 DATA + HEADERS(trailers) -> raw gRPC-Web binary frames
export function http2ToGrpcWebBinary(h2Ptr: usize, h2Len: i32, outPtr: usize, outCap: i32): i32 {
  let i = 0;
  let o = 0;
  while (i + 9 <= h2Len) {
    const fLen = (<i32>load<u8>(h2Ptr + <usize>i) << 16) |
                 (<i32>load<u8>(h2Ptr + <usize>(i + 1)) << 8) |
                  <i32>load<u8>(h2Ptr + <usize>(i + 2));
    const fType = load<u8>(h2Ptr + <usize>(i + 3));
    i += 9;
    if (i + fLen > h2Len) break;

    if (fType == H2_TYPE_DATA) {
      if (o + fLen <= outCap) {
        memory.copy(outPtr + <usize>o, h2Ptr + <usize>i, <usize>fLen);
        o += fLen;
      }
    } else if (fType == H2_TYPE_HEADERS) {
      // Decode HPACK literal header pairs back into CRLF trailer frame with 0x80 prefix
      let p = 0;
      let tLen = 0;
      while (p < fLen) {
        const tag = load<u8>(h2Ptr + <usize>(i + p));
        p++;
        if (tag != 0x00 || p >= fLen) break;
        const kLen = <i32>(load<u8>(h2Ptr + <usize>(i + p)) & 0x7F);
        p++;
        if (p + kLen > fLen) break;
        memory.copy(hpackScratch + <usize>tLen, h2Ptr + <usize>(i + p), <usize>kLen);
        tLen += kLen;
        p += kLen;
        store<u8>(hpackScratch + <usize>(tLen++), 58); // ':'
        store<u8>(hpackScratch + <usize>(tLen++), 32); // ' '
        if (p >= fLen) break;
        const vLen = <i32>(load<u8>(h2Ptr + <usize>(i + p)) & 0x7F);
        p++;
        if (p + vLen > fLen) break;
        memory.copy(hpackScratch + <usize>tLen, h2Ptr + <usize>(i + p), <usize>vLen);
        tLen += vLen;
        p += vLen;
        store<u8>(hpackScratch + <usize>(tLen++), 13);
        store<u8>(hpackScratch + <usize>(tLen++), 10);
      }
      if (o + 5 + tLen <= outCap) {
        store<u8>(outPtr + <usize>(o + 0), GRPC_FLAG_TRAILER);
        store<u8>(outPtr + <usize>(o + 1), <u8>((tLen >> 24) & 0xFF));
        store<u8>(outPtr + <usize>(o + 2), <u8>((tLen >> 16) & 0xFF));
        store<u8>(outPtr + <usize>(o + 3), <u8>((tLen >> 8) & 0xFF));
        store<u8>(outPtr + <usize>(o + 4), <u8>(tLen & 0xFF));
        memory.copy(outPtr + <usize>(o + 5), hpackScratch, <usize>tLen);
        o += 5 + tLen;
      }
    }
    i += fLen;
  }
  return o;
}
