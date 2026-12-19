// Topological bottom-up scratch allocator & 32-bit relative pointer writer

export class ArchiveWriter {
  base: usize = 0;
  cap: i32 = 0;
  pos: i32 = 0;
  err: bool = false;

  init(basePtr: usize, capBytes: i32): void {
    this.base = basePtr;
    this.cap = capBytes;
    this.pos = 0;
    this.err = false;
  }

  align(alignment: i32): i32 {
    const mask = alignment - 1;
    const aligned = (this.pos + mask) & ~mask;
    if (aligned > this.cap) {
      this.err = true;
      return -1;
    }
    if (aligned > this.pos) {
      memory.fill(this.base + <usize>this.pos, 0, <usize>(aligned - this.pos));
      this.pos = aligned;
    }
    return this.pos;
  }

  allocAligned(size: i32, alignment: i32): i32 {
    const off = this.align(alignment);
    if (off < 0 || off + size > this.cap) {
      this.err = true;
      return -1;
    }
    memory.fill(this.base + <usize>off, 0, <usize>size);
    this.pos = off + size;
    return off;
  }

  @inline
  writeRelPtr32(slotOff: i32, targetOff: i32): void {
    const rel: i32 = targetOff - slotOff;
    store<i32>(this.base + <usize>slotOff, rel);
  }

  // rkyv-style 8-byte ArchivedString:
  // If len <= 7: inline! byte[0..6] = chars, byte[7] = (len << 1) | 1 (inline tag bit 0 = 1)
  // If len > 7: out-of-line! bytes[0..3] = relPtr32 to UTF-8 data, bytes[4..7] = (len << 1) | 0
  // Note: stores out-of-line bytes at current cursor, and writes 8-byte ArchivedString at `dstOff`
  writeArchivedStringAt(dstOff: i32, strSrc: usize, strLen: i32): void {
    if (this.err) return;
    if (strLen <= 7) {
      memory.fill(this.base + <usize>dstOff, 0, 8);
      if (strLen > 0) {
        memory.copy(this.base + <usize>dstOff, strSrc, <usize>strLen);
      }
      store<u8>(this.base + <usize>(dstOff + 7), <u8>((strLen << 1) | 1));
    } else {
      const dataOff = this.allocAligned(strLen, 1);
      if (dataOff < 0) return;
      memory.copy(this.base + <usize>dataOff, strSrc, <usize>strLen);
      this.writeRelPtr32(dstOff, dataOff);
      store<u32>(this.base + <usize>(dstOff + 4), <u32>(strLen << 1));
    }
  }
}

@inline
export function fnv1aBytes(ptr: usize, len: i32): u64 {
  let h: u64 = 14695981039346656037;
  for (let i = 0; i < len; i++) {
    h ^= <u64>load<u8>(ptr + <usize>i);
    h *= 1099511628211;
  }
  return h;
}

@inline
export function readArchivedStringPtr(base: usize, strOff: i32): usize {
  const tag = load<u8>(base + <usize>(strOff + 7));
  if ((tag & 1) != 0) {
    return base + <usize>strOff;
  }
  const rel = load<i32>(base + <usize>strOff);
  return base + <usize>(strOff + rel);
}

@inline
export function readArchivedStringLen(base: usize, strOff: i32): i32 {
  const tag = load<u8>(base + <usize>(strOff + 7));
  if ((tag & 1) != 0) {
    return <i32>(tag >> 1);
  }
  const raw = load<u32>(base + <usize>(strOff + 4));
  return <i32>(raw >> 1);
}

@inline
export function archivedStringEquals(
  base: usize,
  strOff: i32,
  otherPtr: usize,
  otherLen: i32
): bool {
  const slen = readArchivedStringLen(base, strOff);
  if (slen != otherLen) return false;
  const sptr = readArchivedStringPtr(base, strOff);
  for (let i = 0; i < slen; i++) {
    if (load<u8>(sptr + <usize>i) != load<u8>(otherPtr + <usize>i)) return false;
  }
  return true;
}
