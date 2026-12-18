import { bitReaderInit, bitReaderRead } from "./bitstream";
import { CLEAR_CODE, EOI_CODE, FIRST_CODE, MAX_CODES } from "./lzw_encoder";

const DEC_PREFIX_PTR: usize = memory.data(4096 * 2);
const DEC_SUFFIX_PTR: usize = memory.data(4096);
const DEC_STACK_PTR: usize = memory.data(4096);

export function lzwDecompress(inPtr: usize, inLen: i32, outPtr: usize, outCap: i32): i32 {
  bitReaderInit(inPtr, inLen);

  for (let i: i32 = 0; i < 256; i++) {
    store<u16>(DEC_PREFIX_PTR + <usize>(i << 1), 0xFFFF);
    store<u8>(DEC_SUFFIX_PTR + <usize>i, <u8>i);
  }

  let nextCode: i32 = FIRST_CODE;
  let codeBits: i32 = 9;
  let oldCode: i32 = -1;
  let firstChar: u8 = 0;
  let outPos: i32 = 0;

  while (true) {
    const code: i32 = bitReaderRead(codeBits);
    if (code < 0) return -1;
    if (code == EOI_CODE) break;

    if (code == CLEAR_CODE) {
      nextCode = FIRST_CODE;
      codeBits = 9;
      oldCode = -1;

      const first: i32 = bitReaderRead(codeBits);
      if (first < 0) return -1;
      if (first == EOI_CODE) break;
      if (first >= 256) return -2;

      firstChar = <u8>first;
      if (outPos >= outCap) return -3;
      store<u8>(outPtr + <usize>outPos, firstChar);
      outPos += 1;
      oldCode = first;
      continue;
    }

    if (oldCode < 0) return -4;

    let stackTop: i32 = 0;
    let cur: i32 = code;

    if (cur == nextCode) {
      // Classic Welch KwKwK edge case
      store<u8>(DEC_STACK_PTR, firstChar);
      stackTop = 1;
      cur = oldCode;
    } else if (cur > nextCode) {
      return -5;
    }

    while (cur >= 256) {
      if (stackTop >= 4096 || cur >= MAX_CODES) return -6;
      const suf: u8 = load<u8>(DEC_SUFFIX_PTR + <usize>cur);
      store<u8>(DEC_STACK_PTR + <usize>stackTop, suf);
      stackTop += 1;
      cur = <i32>load<u16>(DEC_PREFIX_PTR + <usize>(cur << 1));
    }

    firstChar = <u8>cur;
    if (stackTop >= 4096) return -6;
    store<u8>(DEC_STACK_PTR + <usize>stackTop, firstChar);
    stackTop += 1;

    if (outPos + stackTop > outCap) return -3;
    while (stackTop > 0) {
      stackTop -= 1;
      store<u8>(outPtr + <usize>outPos, load<u8>(DEC_STACK_PTR + <usize>stackTop));
      outPos += 1;
    }

    if (nextCode < MAX_CODES) {
      store<u16>(DEC_PREFIX_PTR + <usize>(nextCode << 1), <u16>oldCode);
      store<u8>(DEC_SUFFIX_PTR + <usize>nextCode, firstChar);
      nextCode += 1;
      if (nextCode >= (1 << codeBits) && codeBits < 12) {
        codeBits += 1;
      }
    }

    oldCode = code;
  }

  return outPos;
}
