import { bitWriterFlush, bitWriterInit, bitWriterWrite } from "./bitstream";

export const CLEAR_CODE: i32 = 256;
export const EOI_CODE: i32 = 257;
export const FIRST_CODE: i32 = 258;
export const MAX_CODES: i32 = 4096;

const HASH_SIZE: i32 = 8192;
const HASH_MASK: i32 = HASH_SIZE - 1;

// Open-addressing hash table: keys store (prefix << 8) | suffix or -1; vals store code (258..4095)
const HT_KEYS_PTR: usize = memory.data(8192 * 4);
const HT_VALS_PTR: usize = memory.data(8192 * 2);

export var lastClearCount: u32 = 0;
export var lastDictInserts: u32 = 0;

function resetHashTable(): void {
  for (let i: i32 = 0; i < HASH_SIZE; i++) {
    store<i32>(HT_KEYS_PTR + <usize>(i << 2), -1);
  }
}

@inline
function hashKey(key: i32): i32 {
  const h: u32 = (<u32>key * 0x9E3779B1) >>> 19;
  return <i32>(h & <u32>HASH_MASK);
}

export function lzwCompress(inPtr: usize, inLen: i32, outPtr: usize, outCap: i32): i32 {
  lastClearCount = 0;
  lastDictInserts = 0;

  if (inLen == 0) {
    bitWriterInit(outPtr, outCap);
    if (!bitWriterWrite(CLEAR_CODE, 9)) return -1;
    if (!bitWriterWrite(EOI_CODE, 9)) return -1;
    return bitWriterFlush();
  }

  bitWriterInit(outPtr, outCap);
  resetHashTable();

  let nextCode: i32 = FIRST_CODE;
  let codeBits: i32 = 9;

  if (!bitWriterWrite(CLEAR_CODE, codeBits)) return -1;
  lastClearCount += 1;

  let prefix: i32 = <i32>load<u8>(inPtr);

  for (let i: i32 = 1; i < inLen; i++) {
    const ch: i32 = <i32>load<u8>(inPtr + <usize>i);
    const key: i32 = (prefix << 8) | ch;
    let idx: i32 = hashKey(key);
    let found: i32 = -1;

    while (true) {
      const k: i32 = load<i32>(HT_KEYS_PTR + <usize>(idx << 2));
      if (k == key) {
        found = <i32>load<u16>(HT_VALS_PTR + <usize>(idx << 1));
        break;
      }
      if (k == -1) {
        break;
      }
      idx = (idx + 1) & HASH_MASK;
    }

    if (found != -1) {
      prefix = found;
    } else {
      if (!bitWriterWrite(prefix, codeBits)) return -1;

      if (nextCode < MAX_CODES) {
        store<i32>(HT_KEYS_PTR + <usize>(idx << 2), key);
        store<u16>(HT_VALS_PTR + <usize>(idx << 1), <u16>nextCode);
        nextCode += 1;
        lastDictInserts += 1;

        if (nextCode > (1 << codeBits) && codeBits < 12) {
          codeBits += 1;
        }
      } else {
        if (!bitWriterWrite(CLEAR_CODE, codeBits)) return -1;
        resetHashTable();
        nextCode = FIRST_CODE;
        codeBits = 9;
        lastClearCount += 1;
      }

      prefix = ch;
    }
  }

  if (!bitWriterWrite(prefix, codeBits)) return -1;
  if (nextCode >= (1 << codeBits) && codeBits < 12) {
    // Note: if encoder had added an entry right before EOI, check whether EOI needs +1 bit?
    // No entry is added on final flush of `prefix`, so decoder did NOT add an entry before reading EOI.
  }
  if (!bitWriterWrite(EOI_CODE, codeBits)) return -1;
  return bitWriterFlush();
}
