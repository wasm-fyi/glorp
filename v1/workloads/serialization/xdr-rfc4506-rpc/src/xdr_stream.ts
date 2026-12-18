export const MAX_XDR_BYTES: i32 = 32768;
export const MAX_SCRATCH_BYTES: i32 = 8192;

export const XDR_BUF: usize = memory.data(MAX_XDR_BYTES);
export const SCRATCH_BUF: usize = memory.data(MAX_SCRATCH_BYTES);

export class XdrStream {
  base: usize;
  cap: i32;
  pos: i32;
  end: i32;
  err: bool;

  constructor(base: usize, cap: i32) {
    this.base = base;
    this.cap = cap;
    this.pos = 0;
    this.end = 0;
    this.err = false;
  }

  resetWrite(): void {
    this.pos = 0;
    this.end = 0;
    this.err = false;
  }

  resetRead(length: i32): void {
    this.pos = 0;
    this.end = length;
    this.err = false;
  }

  @inline
  private ensureWrite(bytes: i32): bool {
    if (this.err || this.pos + bytes > this.cap) {
      this.err = true;
      return false;
    }
    return true;
  }

  @inline
  private ensureRead(bytes: i32): bool {
    if (this.err || this.pos + bytes > this.end) {
      this.err = true;
      return false;
    }
    return true;
  }

  writeUint(v: u32): void {
    if (!this.ensureWrite(4)) return;
    const p = this.base + <usize>this.pos;
    store<u8>(p + 0, <u8>((v >> 24) & 0xff));
    store<u8>(p + 1, <u8>((v >> 16) & 0xff));
    store<u8>(p + 2, <u8>((v >> 8) & 0xff));
    store<u8>(p + 3, <u8>(v & 0xff));
    this.pos += 4;
    this.end = this.pos;
  }

  writeInt(v: i32): void {
    this.writeUint(<u32>v);
  }

  writeBool(b: bool): void {
    this.writeUint(b ? 1 : 0);
  }

  writeUhyper(v: u64): void {
    this.writeUint(<u32>(v >> 32));
    this.writeUint(<u32>(v & 0xffffffff));
  }

  writeHyper(v: i64): void {
    this.writeUhyper(<u64>v);
  }

  writeFloat(v: f32): void {
    this.writeUint(reinterpret<u32>(v));
  }

  writeDouble(v: f64): void {
    this.writeUhyper(reinterpret<u64>(v));
  }

  writeFixedOpaque(srcPtr: usize, len: i32): void {
    const pad = (4 - (len & 3)) & 3;
    if (!this.ensureWrite(len + pad)) return;
    const dst = this.base + <usize>this.pos;
    for (let i = 0; i < len; i++) {
      store<u8>(dst + <usize>i, load<u8>(srcPtr + <usize>i));
    }
    for (let i = 0; i < pad; i++) {
      store<u8>(dst + <usize>(len + i), 0);
    }
    this.pos += len + pad;
    this.end = this.pos;
  }

  writeVarOpaque(srcPtr: usize, len: i32, maxLen: i32): void {
    if (len < 0 || len > maxLen) {
      this.err = true;
      return;
    }
    this.writeUint(<u32>len);
    this.writeFixedOpaque(srcPtr, len);
  }

  writeString(s: string, maxLen: i32): void {
    const len = s.length; // ASCII/UTF-8 subset used here
    if (len > maxLen) {
      this.err = true;
      return;
    }
    this.writeUint(<u32>len);
    const pad = (4 - (len & 3)) & 3;
    if (!this.ensureWrite(len + pad)) return;
    const dst = this.base + <usize>this.pos;
    for (let i = 0; i < len; i++) {
      store<u8>(dst + <usize>i, <u8>(s.charCodeAt(i) & 0xff));
    }
    for (let i = 0; i < pad; i++) {
      store<u8>(dst + <usize>(len + i), 0);
    }
    this.pos += len + pad;
    this.end = this.pos;
  }

  readUint(): u32 {
    if (!this.ensureRead(4)) return 0;
    const p = this.base + <usize>this.pos;
    const v: u32 =
      (<u32>load<u8>(p + 0) << 24) |
      (<u32>load<u8>(p + 1) << 16) |
      (<u32>load<u8>(p + 2) << 8) |
      <u32>load<u8>(p + 3);
    this.pos += 4;
    return v;
  }

  readInt(): i32 {
    return <i32>this.readUint();
  }

  readBool(): bool {
    const v = this.readUint();
    if (v > 1) this.err = true;
    return v == 1;
  }

  readUhyper(): u64 {
    const hi = <u64>this.readUint();
    const lo = <u64>this.readUint();
    return (hi << 32) | lo;
  }

  readHyper(): i64 {
    return <i64>this.readUhyper();
  }

  readFloat(): f32 {
    return reinterpret<f32>(this.readUint());
  }

  readDouble(): f64 {
    return reinterpret<f64>(this.readUhyper());
  }

  readFixedOpaque(dstPtr: usize, len: i32): void {
    const pad = (4 - (len & 3)) & 3;
    if (!this.ensureRead(len + pad)) return;
    const src = this.base + <usize>this.pos;
    for (let i = 0; i < len; i++) {
      store<u8>(dstPtr + <usize>i, load<u8>(src + <usize>i));
    }
    for (let i = 0; i < pad; i++) {
      if (load<u8>(src + <usize>(len + i)) != 0) {
        this.err = true;
      }
    }
    this.pos += len + pad;
  }

  readVarOpaque(dstPtr: usize, maxLen: i32): i32 {
    const len = <i32>this.readUint();
    if (len < 0 || len > maxLen) {
      this.err = true;
      return 0;
    }
    this.readFixedOpaque(dstPtr, len);
    return len;
  }

  readStringHash(maxLen: i32): u64 {
    const len = <i32>this.readUint();
    if (len < 0 || len > maxLen) {
      this.err = true;
      return 0;
    }
    const pad = (4 - (len & 3)) & 3;
    if (!this.ensureRead(len + pad)) return 0;
    const src = this.base + <usize>this.pos;
    let h: u64 = 14695981039346656037;
    for (let i = 0; i < len; i++) {
      h ^= <u64>load<u8>(src + <usize>i);
      h *= 1099511628211;
    }
    for (let i = 0; i < pad; i++) {
      if (load<u8>(src + <usize>(len + i)) != 0) {
        this.err = true;
      }
    }
    this.pos += len + pad;
    return h;
  }
}
