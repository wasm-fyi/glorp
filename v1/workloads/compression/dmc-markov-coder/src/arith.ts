// 16-bit binary arithmetic coder with E1/E2/E3 underflow scaling

const HALF: u32 = 0x8000;
const FIRST_QTR: u32 = 0x4000;
const THIRD_QTR: u32 = 0xC000;

export const MAX_OUT_BYTES: u32 = 16384;
const outBuf = memory.data(MAX_OUT_BYTES);

let outByteLen: u32 = 0;
let bitAccum: u32 = 0;
let bitCount: u32 = 0;

let encLow: u32 = 0;
let encHigh: u32 = 0xFFFF;
let encFollow: u32 = 0;

let decInLen: u32 = 0;
let decBytePos: u32 = 0;
let decBitBuf: u32 = 0;
let decBitsLeft: u32 = 0;
let decLow: u32 = 0;
let decHigh: u32 = 0xFFFF;
let decVal: u32 = 0;

@inline
function emitRawBit(b: u32): void {
  bitAccum = (bitAccum << 1) | (b & 1);
  bitCount++;
  if (bitCount == 8) {
    if (outByteLen < MAX_OUT_BYTES) {
      store<u8>(outBuf + outByteLen, <u8>bitAccum);
      outByteLen++;
    }
    bitAccum = 0;
    bitCount = 0;
  }
}

@inline
function emitBitPlusFollow(b: u32): void {
  emitRawBit(b);
  const inv = b ^ 1;
  while (encFollow > 0) {
    emitRawBit(inv);
    encFollow--;
  }
}

export function startEncode(): void {
  outByteLen = 0;
  bitAccum = 0;
  bitCount = 0;
  encLow = 0;
  encHigh = 0xFFFF;
  encFollow = 0;
}

export function encodeBit(bit: u32, p0: u32): void {
  const range = (encHigh - encLow) + 1;
  const mid = encLow + ((range * p0) >> 12);
  if (bit == 0) {
    encHigh = mid - 1;
  } else {
    encLow = mid;
  }

  while (true) {
    if (encHigh < HALF) {
      emitBitPlusFollow(0);
    } else if (encLow >= HALF) {
      emitBitPlusFollow(1);
      encLow -= HALF;
      encHigh -= HALF;
    } else if (encLow >= FIRST_QTR && encHigh < THIRD_QTR) {
      encFollow++;
      encLow -= FIRST_QTR;
      encHigh -= FIRST_QTR;
    } else {
      break;
    }
    encLow = encLow << 1;
    encHigh = (encHigh << 1) | 1;
  }
}

export function finishEncode(): u32 {
  encFollow++;
  if (encLow < FIRST_QTR) {
    emitBitPlusFollow(0);
  } else {
    emitBitPlusFollow(1);
  }
  if (bitCount > 0) {
    bitAccum <<= (8 - bitCount);
    if (outByteLen < MAX_OUT_BYTES) {
      store<u8>(outBuf + outByteLen, <u8>bitAccum);
      outByteLen++;
    }
  }
  return outByteLen;
}

@inline
export function readEncodedByte(idx: u32): u8 {
  return load<u8>(outBuf + idx);
}

@inline
function pullBit(): u32 {
  if (decBitsLeft == 0) {
    if (decBytePos < decInLen) {
      decBitBuf = <u32>load<u8>(outBuf + decBytePos);
      decBytePos++;
    } else {
      decBitBuf = 0;
    }
    decBitsLeft = 8;
  }
  decBitsLeft--;
  return (decBitBuf >> decBitsLeft) & 1;
}

export function startDecode(encodedLen: u32): void {
  decInLen = encodedLen;
  decBytePos = 0;
  decBitBuf = 0;
  decBitsLeft = 0;
  decLow = 0;
  decHigh = 0xFFFF;
  decVal = 0;
  for (let i: u32 = 0; i < 16; i++) {
    decVal = (decVal << 1) | pullBit();
  }
}

export function decodeBit(p0: u32): u32 {
  const range = (decHigh - decLow) + 1;
  const mid = decLow + ((range * p0) >> 12);
  let bit: u32;
  if (decVal < mid) {
    bit = 0;
    decHigh = mid - 1;
  } else {
    bit = 1;
    decLow = mid;
  }

  while (true) {
    if (decHigh < HALF) {
      // keep in lower half
    } else if (decLow >= HALF) {
      decVal -= HALF;
      decLow -= HALF;
      decHigh -= HALF;
    } else if (decLow >= FIRST_QTR && decHigh < THIRD_QTR) {
      decVal -= FIRST_QTR;
      decLow -= FIRST_QTR;
      decHigh -= FIRST_QTR;
    } else {
      break;
    }
    decLow = decLow << 1;
    decHigh = (decHigh << 1) | 1;
    decVal = (decVal << 1) | pullBit();
  }
  return bit;
}
