// Postcard LEB128 varint + ZigZag + saturating float-to-int quantization

@inline
export function zigzag32(v: i32): u32 {
  return <u32>((v << 1) ^ (v >> 31));
}

@inline
export function unzigzag32(v: u32): i32 {
  return <i32>((v >> 1) ^ (0 - (v & 1)));
}

@inline
export function zigzag64(v: i64): u64 {
  return <u64>((v << 1) ^ (v >> 63));
}

@inline
export function unzigzag64(v: u64): i64 {
  return <i64>((v >> 1) ^ (0 - (v & 1)));
}

export class VarintCursor {
  ptr: usize = 0;
  pos: i32 = 0;
  limit: i32 = 0;
  err: bool = false;

  init(ptr: usize, limit: i32): void {
    this.ptr = ptr;
    this.pos = 0;
    this.limit = limit;
    this.err = false;
  }

  @inline
  writeU8(v: u8): void {
    if (this.pos >= this.limit) {
      this.err = true;
      return;
    }
    store<u8>(this.ptr + <usize>this.pos, v);
    this.pos++;
  }

  @inline
  readU8(): u8 {
    if (this.pos >= this.limit) {
      this.err = true;
      return 0;
    }
    const v = load<u8>(this.ptr + <usize>this.pos);
    this.pos++;
    return v;
  }

  writeVarintU32(val: u32): void {
    let v = val;
    while (v >= 0x80) {
      this.writeU8(<u8>((v & 0x7F) | 0x80));
      v >>= 7;
    }
    this.writeU8(<u8>v);
  }

  readVarintU32(): u32 {
    let out: u32 = 0;
    let shift: u32 = 0;
    for (let i = 0; i < 5; i++) {
      const b = this.readU8();
      if (this.err) return 0;
      if (i == 4 && b > 0x0F) {
        this.err = true;
        return 0;
      }
      out |= (<u32>(b & 0x7F)) << shift;
      if ((b & 0x80) == 0) return out;
      shift += 7;
    }
    this.err = true;
    return 0;
  }

  writeVarintU64(val: u64): void {
    let v = val;
    while (v >= 0x80) {
      this.writeU8(<u8>((v & 0x7F) | 0x80));
      v >>= 7;
    }
    this.writeU8(<u8>v);
  }

  readVarintU64(): u64 {
    let out: u64 = 0;
    let shift: u64 = 0;
    for (let i = 0; i < 10; i++) {
      const b = this.readU8();
      if (this.err) return 0;
      if (i == 9 && b > 0x01) {
        this.err = true;
        return 0;
      }
      out |= (<u64>(b & 0x7F)) << shift;
      if ((b & 0x80) == 0) return out;
      shift += 7;
    }
    this.err = true;
    return 0;
  }

  @inline
  writeVarintI32(val: i32): void {
    this.writeVarintU32(zigzag32(val));
  }

  @inline
  readVarintI32(): i32 {
    return unzigzag32(this.readVarintU32());
  }

  @inline
  writeVarintI64(val: i64): void {
    this.writeVarintU64(zigzag64(val));
  }

  @inline
  readVarintI64(): i64 {
    return unzigzag64(this.readVarintU64());
  }

  writeBytes(src: usize, len: i32): void {
    this.writeVarintU32(<u32>len);
    if (this.err || this.pos + len > this.limit) {
      this.err = true;
      return;
    }
    if (len > 0) {
      memory.copy(this.ptr + <usize>this.pos, src, <usize>len);
      this.pos += len;
    }
  }
}

// Saturating float-to-int quantization helpers (emits i32.trunc_sat_f64_s / i64.trunc_sat_f64_s)
@inline
export function satQuantizeI32(x: f64, scale: f64): i32 {
  const scaled = x * scale;
  const rounded = scaled >= 0.0 ? scaled + 0.5 : scaled - 0.5;
  return <i32>rounded;
}

@inline
export function satQuantizeI64(x: f64, scale: f64): i64 {
  const scaled = x * scale;
  const rounded = scaled >= 0.0 ? scaled + 0.5 : scaled - 0.5;
  return <i64>rounded;
}
