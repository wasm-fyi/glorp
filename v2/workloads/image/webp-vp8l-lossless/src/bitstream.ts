// VP8L Little-Endian Bitstream Reader & Writer + Prefix-Coded Length/Distance Tables

export const MAX_BITSTREAM_BYTES: i32 = 262144;
export const BITSTREAM_BUF: usize = memory.data(262144);

export class BitReader {
  buf: usize;
  byteLen: i32;
  bytePos: i32;
  bitBuf: u64;
  bitCount: i32;

  constructor(buf: usize, byteLen: i32) {
    this.buf = buf;
    this.byteLen = byteLen;
    this.bytePos = 0;
    this.bitBuf = 0;
    this.bitCount = 0;
  }

  @inline
  fill(): void {
    while (this.bitCount <= 56 && this.bytePos < this.byteLen) {
      const b: u64 = <u64>load<u8>(this.buf + <usize>this.bytePos);
      this.bitBuf |= b << <u64>this.bitCount;
      this.bitCount += 8;
      this.bytePos++;
    }
  }

  @inline
  peekBits(n: i32): u32 {
    if (this.bitCount < n) this.fill();
    return <u32>(this.bitBuf & ((1 << n) - 1));
  }

  @inline
  dropBits(n: i32): void {
    this.bitBuf >>= <u64>n;
    this.bitCount -= n;
  }

  @inline
  readBits(n: i32): u32 {
    if (n == 0) return 0;
    if (this.bitCount < n) this.fill();
    const val: u32 = <u32>(this.bitBuf & ((<u64>1 << n) - 1));
    this.bitBuf >>= <u64>n;
    this.bitCount -= n;
    return val;
  }
}

export class BitWriter {
  buf: usize;
  bytePos: i32;
  bitBuf: u64;
  bitCount: i32;

  constructor(buf: usize) {
    this.buf = buf;
    this.bytePos = 0;
    this.bitBuf = 0;
    this.bitCount = 0;
  }

  @inline
  writeBits(val: u32, n: i32): void {
    if (n == 0) return;
    const masked: u64 = (<u64>val) & ((<u64>1 << n) - 1);
    this.bitBuf |= masked << <u64>this.bitCount;
    this.bitCount += n;
    while (this.bitCount >= 8) {
      store<u8>(this.buf + <usize>this.bytePos, <u8>(this.bitBuf & 0xff));
      this.bytePos++;
      this.bitBuf >>= 8;
      this.bitCount -= 8;
    }
  }

  flush(): i32 {
    if (this.bitCount > 0) {
      store<u8>(this.buf + <usize>this.bytePos, <u8>(this.bitBuf & 0xff));
      this.bytePos++;
      this.bitBuf = 0;
      this.bitCount = 0;
    }
    return this.bytePos;
  }
}

// VP8L prefix code decoding for LZ77 length and distance symbols (RFC / WebP Lossless spec)
@inline
export function decodePrefixValue(br: BitReader, prefixCode: i32): i32 {
  if (prefixCode < 4) {
    return prefixCode + 1;
  }
  const extraBits: i32 = (prefixCode - 2) >> 1;
  const offset: i32 = (2 + (prefixCode & 1)) << extraBits;
  const extra: i32 = <i32>br.readBits(extraBits);
  return offset + extra + 1;
}

// Encode a length/distance >= 1 into (prefixCode, extraVal, extraBits)
export function encodePrefixCode(value: i32): i32 {
  // Returns packed (prefixCode << 20) | (extraBits << 16) | extraVal
  if (value <= 4) {
    return (value - 1) << 20;
  }
  const v: u32 = <u32>(value - 1);
  const highestBit: i32 = 31 - clz<u32>(v);
  const extraBits: i32 = highestBit - 1;
  const secondBit: i32 = <i32>((v >> extraBits) & 1);
  const prefixCode: i32 = 2 + (extraBits << 1) + secondBit;
  const base: i32 = (2 + secondBit) << extraBits;
  const extraVal: i32 = <i32>v - base;
  return (prefixCode << 20) | (extraBits << 16) | extraVal;
}
