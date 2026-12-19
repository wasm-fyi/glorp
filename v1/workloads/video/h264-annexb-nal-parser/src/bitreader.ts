// Zero-copy RBSP bitreader with integrated Annex-B emulation-prevention byte (0x00 0x00 0x03) removal.
// Operates directly over a linear-memory byte range [basePtr, endPtr) with no heap allocations.

export class RbspBitReader {
  ptr: usize = 0;
  endPtr: usize = 0;
  curByte: u32 = 0;
  bitPos: i32 = 8; // 8 means need to load next byte
  zeroCount: i32 = 0;
  emulRemoved: u32 = 0;
  eof: bool = false;

  reset(basePtr: usize, len: usize): void {
    this.ptr = basePtr;
    this.endPtr = basePtr + len;
    this.curByte = 0;
    this.bitPos = 8;
    this.zeroCount = 0;
    this.emulRemoved = 0;
    this.eof = false;
  }

  private nextRbspByte(): u32 {
    while (this.ptr < this.endPtr) {
      const b = <u32>load<u8>(this.ptr);
      this.ptr += 1;
      if (this.zeroCount == 2 && b == 0x03) {
        // Skip emulation_prevention_three_byte and reset zero run
        this.zeroCount = 0;
        this.emulRemoved += 1;
        continue;
      }
      if (b == 0x00) {
        this.zeroCount += 1;
      } else {
        this.zeroCount = 0;
      }
      return b;
    }
    this.eof = true;
    return 0;
  }

  readBit(): u32 {
    if (this.bitPos >= 8) {
      this.curByte = this.nextRbspByte();
      if (this.eof) return 0;
      this.bitPos = 0;
    }
    const bit = (this.curByte >> <u32>(7 - this.bitPos)) & 1;
    this.bitPos += 1;
    return bit;
  }

  readBits(n: i32): u32 {
    let val: u32 = 0;
    for (let i: i32 = 0; i < n; i++) {
      val = (val << 1) | this.readBit();
    }
    return val;
  }

  readFlag(): bool {
    return this.readBit() != 0;
  }

  // Unsigned 0-th order Exp-Golomb code ue(v): leadingZeroBits zeros, '1', then leadingZeroBits suffix bits.
  readUE(): u32 {
    let leadingZeros: i32 = 0;
    while (!this.eof && this.readBit() == 0) {
      leadingZeros += 1;
      if (leadingZeros > 31) {
        this.eof = true;
        return 0;
      }
    }
    if (this.eof || leadingZeros == 0) return 0;
    const suffix = this.readBits(leadingZeros);
    return ((<u32>1 << <u32>leadingZeros) - 1) + suffix;
  }

  // Signed Exp-Golomb code se(v): maps ue = 0->0, 1->+1, 2->-1, 3->+2, 4->-2, ...
  readSE(): i32 {
    const code = this.readUE();
    if (code == 0) return 0;
    const mag = <i32>((code + 1) >> 1);
    return (code & 1) != 0 ? mag : -mag;
  }
}

// Helper for synthesizing valid Annex-B RBSP + emulation prevention streams into static buffers.
export class AnnexBStreamWriter {
  bufPtr: usize = 0;
  pos: usize = 0;

  reset(basePtr: usize): void {
    this.bufPtr = basePtr;
    this.pos = 0;
  }

  writeByteRaw(b: u8): void {
    store<u8>(this.bufPtr + this.pos, b);
    this.pos += 1;
  }

  writeStartCode(fourByte: bool): void {
    if (fourByte) this.writeByteRaw(0x00);
    this.writeByteRaw(0x00);
    this.writeByteRaw(0x00);
    this.writeByteRaw(0x01);
  }

  writeRbspWithEmulPrevention(rbspPtr: usize, rbspLen: usize): void {
    let zeros: i32 = 0;
    for (let i: usize = 0; i < rbspLen; i++) {
      const b = load<u8>(rbspPtr + i);
      if (zeros == 2 && b <= 0x03) {
        this.writeByteRaw(0x03);
        zeros = 0;
      }
      this.writeByteRaw(b);
      if (b == 0x00) {
        zeros += 1;
      } else {
        zeros = 0;
      }
    }
  }
}

export class BitWriter {
  bufPtr: usize = 0;
  bytePos: usize = 0;
  curByte: u32 = 0;
  bitCount: i32 = 0;

  reset(basePtr: usize): void {
    this.bufPtr = basePtr;
    this.bytePos = 0;
    this.curByte = 0;
    this.bitCount = 0;
  }

  writeBit(bit: u32): void {
    this.curByte = (this.curByte << 1) | (bit & 1);
    this.bitCount += 1;
    if (this.bitCount == 8) {
      store<u8>(this.bufPtr + this.bytePos, <u8>this.curByte);
      this.bytePos += 1;
      this.curByte = 0;
      this.bitCount = 0;
    }
  }

  writeBits(val: u32, n: i32): void {
    for (let i: i32 = n - 1; i >= 0; i--) {
      this.writeBit((val >> <u32>i) & 1);
    }
  }

  writeUE(val: u32): void {
    const code = val + 1;
    let bits: i32 = 0;
    let tmp = code;
    while (tmp > 0) {
      bits += 1;
      tmp >>= 1;
    }
    const zeros = bits - 1;
    for (let i: i32 = 0; i < zeros; i++) this.writeBit(0);
    this.writeBits(code, bits);
  }

  writeSE(val: i32): void {
    if (val == 0) {
      this.writeUE(0);
    } else if (val > 0) {
      this.writeUE(<u32>(val * 2 - 1));
    } else {
      this.writeUE(<u32>(-val * 2));
    }
  }

  writeRbspTrailingBits(): usize {
    this.writeBit(1);
    while (this.bitCount != 0) {
      this.writeBit(0);
    }
    return this.bytePos;
  }
}
