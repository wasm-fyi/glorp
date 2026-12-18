// LSB-first variable-width (9..12-bit) bitstream packer & unpacker
// operating over static linear memory buffers.

export var bwPtr: usize = 0;
export var bwPos: i32 = 0;
export var bwCap: i32 = 0;
export var bwBuf: u32 = 0;
export var bwBits: i32 = 0;

export function bitWriterInit(ptr: usize, cap: i32): void {
  bwPtr = ptr;
  bwPos = 0;
  bwCap = cap;
  bwBuf = 0;
  bwBits = 0;
}

export function bitWriterWrite(code: i32, width: i32): bool {
  const mask: u32 = (<u32>1 << width) - 1;
  bwBuf |= (<u32>code & mask) << bwBits;
  bwBits += width;

  while (bwBits >= 8) {
    if (bwPos >= bwCap) return false;
    store<u8>(bwPtr + <usize>bwPos, <u8>(bwBuf & 0xFF));
    bwPos += 1;
    bwBuf >>>= 8;
    bwBits -= 8;
  }
  return true;
}

export function bitWriterFlush(): i32 {
  if (bwBits > 0) {
    if (bwPos >= bwCap) return -1;
    store<u8>(bwPtr + <usize>bwPos, <u8>(bwBuf & 0xFF));
    bwPos += 1;
    bwBuf = 0;
    bwBits = 0;
  }
  return bwPos;
}

export var brPtr: usize = 0;
export var brPos: i32 = 0;
export var brLen: i32 = 0;
export var brBuf: u32 = 0;
export var brBits: i32 = 0;

export function bitReaderInit(ptr: usize, len: i32): void {
  brPtr = ptr;
  brPos = 0;
  brLen = len;
  brBuf = 0;
  brBits = 0;
}

export function bitReaderRead(width: i32): i32 {
  while (brBits < width) {
    if (brPos >= brLen) return -1;
    const b: u32 = <u32>load<u8>(brPtr + <usize>brPos);
    brPos += 1;
    brBuf |= b << brBits;
    brBits += 8;
  }
  const mask: u32 = (<u32>1 << width) - 1;
  const val: i32 = <i32>(brBuf & mask);
  brBuf >>>= width;
  brBits -= width;
  return val;
}
