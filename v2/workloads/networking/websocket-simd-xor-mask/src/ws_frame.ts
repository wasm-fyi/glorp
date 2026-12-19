import { UTF8_ACCEPT, UTF8_REJECT, utf8Step } from "./utf8_dfa";

export const OP_CONT: u32 = 0x0;
export const OP_TEXT: u32 = 0x1;
export const OP_BIN: u32 = 0x2;
export const OP_CLOSE: u32 = 0x8;
export const OP_PING: u32 = 0x9;
export const OP_PONG: u32 = 0xA;

export class FrameParseResult {
  fin: bool = false;
  opcode: u32 = 0;
  masked: bool = false;
  headerLen: i32 = 0;
  payloadLen: i32 = 0;
  maskKey: u32 = 0;
  utf8StateOut: u32 = UTF8_ACCEPT;
  asciiFastHits: u32 = 0;
  valid: bool = false;
}

export function unmaskAndValidateFrame(
  framePtr: usize,
  availLen: i32,
  utf8StateIn: u32,
  isTextStream: bool,
  out: FrameParseResult
): void {
  out.valid = false;
  out.asciiFastHits = 0;
  if (availLen < 2) return;

  const b0 = load<u8>(framePtr);
  const b1 = load<u8>(framePtr + 1);
  if ((b0 & 0x70) != 0) return; // RSV1..3 must be 0

  out.fin = (b0 & 0x80) != 0;
  out.opcode = <u32>(b0 & 0x0F);
  out.masked = (b1 & 0x80) != 0;

  let len7: i32 = <i32>(b1 & 0x7F);
  let off: i32 = 2;
  if (len7 == 126) {
    if (availLen < 4) return;
    len7 = (<i32>load<u8>(framePtr + 2) << 8) | <i32>load<u8>(framePtr + 3);
    if (len7 < 126) return;
    off = 4;
  } else if (len7 == 127) {
    if (availLen < 10) return;
    const hi = ((<u32>load<u8>(framePtr + 2) << 24) |
                (<u32>load<u8>(framePtr + 3) << 16) |
                (<u32>load<u8>(framePtr + 4) << 8) |
                <u32>load<u8>(framePtr + 5));
    if (hi != 0) return;
    const lo = ((<u32>load<u8>(framePtr + 6) << 24) |
                (<u32>load<u8>(framePtr + 7) << 16) |
                (<u32>load<u8>(framePtr + 8) << 8) |
                <u32>load<u8>(framePtr + 9));
    if (lo < 65536 || lo > 65536) return;
    len7 = <i32>lo;
    off = 10;
  }

  let maskKeyLE: u32 = 0;
  if (out.masked) {
    if (availLen < off + 4) return;
    maskKeyLE = load<u32>(framePtr + <usize>off);
    off += 4;
  }
  if (availLen < off + len7) return;

  out.headerLen = off;
  out.payloadLen = len7;
  out.maskKey = maskKeyLE;

  const payloadPtr = framePtr + <usize>off;
  let uState = utf8StateIn;
  let i: i32 = 0;

  if (out.masked) {
    // Unaligned prologue up to 16-byte boundary
    while (i < len7 && ((<u32>(payloadPtr + <usize>i) & 15) != 0)) {
      const mByte = <u8>((maskKeyLE >> (<u32>(i & 3) * 8)) & 0xFF);
      const plain = load<u8>(payloadPtr + <usize>i) ^ mByte;
      store<u8>(payloadPtr + <usize>i, plain);
      if (isTextStream && uState != UTF8_REJECT) {
        uState = utf8Step(uState, plain);
      }
      i++;
    }

    // Rotate 4-byte little-endian key so lane 0 matches `i & 3`
    const shiftBits: u32 = (<u32>(i & 3)) * 8;
    const alignedKey: u32 = shiftBits == 0 ? maskKeyLE : ((maskKeyLE >> shiftBits) | (maskKeyLE << (32 - shiftBits)));
    const maskVec = i32x4.splat(<i32>alignedKey);

    // Aligned 16-byte SIMD128 unmask + ASCII fast-path check
    while (i + 16 <= len7) {
      const addr = payloadPtr + <usize>i;
      const cipherVec = v128.load(addr);
      const plainVec = v128.xor(cipherVec, maskVec);
      v128.store(addr, plainVec);

      if (isTextStream) {
        if (uState == UTF8_ACCEPT && i8x16.bitmask(plainVec) == 0) {
          out.asciiFastHits++;
        } else if (uState != UTF8_REJECT) {
          for (let k: i32 = 0; k < 16; k++) {
            uState = utf8Step(uState, load<u8>(addr + <usize>k));
            if (uState == UTF8_REJECT) break;
          }
        }
      }
      i += 16;
    }

    // Tail bytes (< 16)
    while (i < len7) {
      const mByte = <u8>((maskKeyLE >> (<u32>(i & 3) * 8)) & 0xFF);
      const plain = load<u8>(payloadPtr + <usize>i) ^ mByte;
      store<u8>(payloadPtr + <usize>i, plain);
      if (isTextStream && uState != UTF8_REJECT) {
        uState = utf8Step(uState, plain);
      }
      i++;
    }
  } else if (isTextStream) {
    while (i + 16 <= len7) {
      const addr = payloadPtr + <usize>i;
      const plainVec = v128.load(addr);
      if (uState == UTF8_ACCEPT && i8x16.bitmask(plainVec) == 0) {
        out.asciiFastHits++;
      } else if (uState != UTF8_REJECT) {
        for (let k: i32 = 0; k < 16; k++) {
          uState = utf8Step(uState, load<u8>(addr + <usize>k));
          if (uState == UTF8_REJECT) break;
        }
      }
      i += 16;
    }
    while (i < len7) {
      if (uState != UTF8_REJECT) {
        uState = utf8Step(uState, load<u8>(payloadPtr + <usize>i));
      }
      i++;
    }
  }

  out.utf8StateOut = uState;
  out.valid = true;
}
