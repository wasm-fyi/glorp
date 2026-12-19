import "./abort";
import { UTF8_ACCEPT, UTF8_REJECT, utf8ScanSimd } from "./utf8_dfa";
import { FrameParseResult, OP_BIN, OP_CONT, OP_PING, OP_TEXT, unmaskAndValidateFrame } from "./ws_frame";

const BUF_CAP: usize = 32768;
const FRAME_BUF: usize = memory.data(BUF_CAP);
const PLAIN_SCRATCH: usize = memory.data(4096);

function writeMaskedFrame(
  dstPtr: usize,
  fin: bool,
  opcode: u32,
  maskKeyLE: u32,
  plainPtr: usize,
  len: i32
): i32 {
  let off: i32 = 0;
  store<u8>(dstPtr, <u8>((fin ? 0x80 : 0) | (opcode & 0x0F)));
  if (len < 126) {
    store<u8>(dstPtr + 1, <u8>(0x80 | len));
    off = 2;
  } else {
    store<u8>(dstPtr + 1, <u8>(0x80 | 126));
    store<u8>(dstPtr + 2, <u8>((len >> 8) & 0xFF));
    store<u8>(dstPtr + 3, <u8>(len & 0xFF));
    off = 4;
  }
  store<u32>(dstPtr + <usize>off, maskKeyLE);
  off += 4;
  for (let i: i32 = 0; i < len; i++) {
    const mByte = <u8>((maskKeyLE >> (<u32>(i & 3) * 8)) & 0xFF);
    store<u8>(dstPtr + <usize>(off + i), load<u8>(plainPtr + <usize>i) ^ mByte);
  }
  return off + len;
}

function hashBytes(seed: u64, ptr: usize, len: i32): u64 {
  let h = seed;
  for (let i: i32 = 0; i < len; i++) {
    h = (h ^ <u64>load<u8>(ptr + <usize>i)) * 1099511628211;
  }
  return h;
}

export function benchmark(): u64 {
  let hash: u64 = 14695981039346656037;
  const res = new FrameParseResult();

  let totalAsciiFast: u32 = 0;
  let totalUtf8Ok: u32 = 0;
  let totalUtf8Bad: u32 = 0;

  // Sweep varied unaligned offsets (0..15) & payload lengths (ASCII JSON, multi-byte UTF-8, fragmented, binary)
  for (let round: i32 = 0; round < 32; round++) {
    const alignOffset: usize = <usize>(round & 15);
    const keyLE: u32 = 0xA55A1234 ^ (<u32>round * 0x01010101);

    // 1. Extended-length ASCII JSON telemetry text frame (700..1500 bytes)
    const asciiLen: i32 = 700 + (round * 23) % 800;
    for (let i: i32 = 0; i < asciiLen; i++) {
      const ch: u8 = <u8>(0x20 + ((i + round * 7) % 95));
      store<u8>(PLAIN_SCRATCH + <usize>i, ch);
    }
    const fPtr1 = FRAME_BUF + alignOffset;
    const fLen1 = writeMaskedFrame(fPtr1, true, OP_TEXT, keyLE, PLAIN_SCRATCH, asciiLen);
    unmaskAndValidateFrame(fPtr1, fLen1, UTF8_ACCEPT, true, res);
    if (!res.valid || res.utf8StateOut != UTF8_ACCEPT) return 0xBAD00001;
    totalAsciiFast += res.asciiFastHits;
    totalUtf8Ok++;
    hash = hashBytes(hash, fPtr1 + <usize>res.headerLen, res.payloadLen);

    // 2. Fragmented UTF-8 text message split mid-3-byte codepoint (E2 82 AC = Euro sign) across 2 frames
    for (let i: i32 = 0; i < 64; i++) {
      store<u8>(PLAIN_SCRATCH + <usize>i, <u8>(0x41 + (i % 26)));
    }
    // Split 3-byte UTF-8 sequence at index 64..66 across frame A (65 bytes) and frame B (1 + 48 bytes)
    store<u8>(PLAIN_SCRATCH + 64, 0xE2);
    store<u8>(PLAIN_SCRATCH + 65, 0x82);
    store<u8>(PLAIN_SCRATCH + 66, 0xAC);
    for (let i: i32 = 67; i < 120; i++) {
      store<u8>(PLAIN_SCRATCH + <usize>i, <u8>(0x61 + (i % 26)));
    }

    const fPtr2a = FRAME_BUF + 2048 + alignOffset;
    const fLen2a = writeMaskedFrame(fPtr2a, false, OP_TEXT, keyLE ^ 0x11223344, PLAIN_SCRATCH, 65);
    unmaskAndValidateFrame(fPtr2a, fLen2a, UTF8_ACCEPT, true, res);
    if (!res.valid || res.utf8StateOut == UTF8_ACCEPT || res.utf8StateOut == UTF8_REJECT) {
      return 0xBAD00002;
    }
    const midState = res.utf8StateOut;
    hash = hashBytes(hash, fPtr2a + <usize>res.headerLen, res.payloadLen);

    const fPtr2b = FRAME_BUF + 4096 + alignOffset;
    const fLen2b = writeMaskedFrame(fPtr2b, true, OP_CONT, keyLE ^ 0x55667788, PLAIN_SCRATCH + 65, 55);
    unmaskAndValidateFrame(fPtr2b, fLen2b, midState, true, res);
    if (!res.valid || res.utf8StateOut != UTF8_ACCEPT) {
      return 0xBAD00003;
    }
    totalUtf8Ok++;
    hash = hashBytes(hash, fPtr2b + <usize>res.headerLen, res.payloadLen);

    // 3. Binary frame (all byte values 0..255, must NOT run UTF-8 check)
    const binLen: i32 = 512 + (round & 7) * 64;
    for (let i: i32 = 0; i < binLen; i++) {
      store<u8>(PLAIN_SCRATCH + <usize>i, <u8>((i * 13 + round * 37) & 0xFF));
    }
    const fPtr3 = FRAME_BUF + 8192 + alignOffset;
    const fLen3 = writeMaskedFrame(fPtr3, true, OP_BIN, keyLE ^ 0xCAFEBABE, PLAIN_SCRATCH, binLen);
    unmaskAndValidateFrame(fPtr3, fLen3, UTF8_ACCEPT, false, res);
    if (!res.valid) return 0xBAD00004;
    hash = hashBytes(hash, fPtr3 + <usize>res.headerLen, res.payloadLen);

    // 4. Invalid UTF-8 overlong/surrogate sequence in text frame -> must reject
    if ((round & 3) == 0) {
      for (let i: i32 = 0; i < 48; i++) {
        store<u8>(PLAIN_SCRATCH + <usize>i, 0x41);
      }
      // Inject UTF-16 surrogate U+D800 (ED A0 80) at offset 20
      store<u8>(PLAIN_SCRATCH + 20, 0xED);
      store<u8>(PLAIN_SCRATCH + 21, 0xA0);
      store<u8>(PLAIN_SCRATCH + 22, 0x80);
      const fPtr4 = FRAME_BUF + 16384 + alignOffset;
      const fLen4 = writeMaskedFrame(fPtr4, true, OP_TEXT, keyLE, PLAIN_SCRATCH, 48);
      unmaskAndValidateFrame(fPtr4, fLen4, UTF8_ACCEPT, true, res);
      if (res.utf8StateOut != UTF8_REJECT) return 0xBAD00005;
      if (utf8ScanSimd(fPtr4 + <usize>res.headerLen, 48, UTF8_ACCEPT) != UTF8_REJECT) return 0xBAD00006;
      totalUtf8Bad++;
    }

    // 5. Ping control frame
    const pingPtr = FRAME_BUF + 20480 + alignOffset;
    const pingLen = writeMaskedFrame(pingPtr, true, OP_PING, keyLE, PLAIN_SCRATCH, 16);
    unmaskAndValidateFrame(pingPtr, pingLen, UTF8_ACCEPT, false, res);
    if (!res.valid || res.opcode != OP_PING) return 0xBAD00007;
    hash = (hash ^ <u64>res.payloadLen) * 1099511628211;
  }

  hash = (hash ^ (<u64>totalAsciiFast << 32) ^ (<u64>totalUtf8Ok << 8) ^ <u64>totalUtf8Bad) * 1099511628211;
  return hash;
}
