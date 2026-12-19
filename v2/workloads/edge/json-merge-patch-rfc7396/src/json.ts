// Arena-backed key-sorted JSON parser & canonical serializer in AssemblyScript.
// Uses SIMD128 for fast byte-block comparison and bulk-memory (memory.copy).

export const NODE_NULL: i32 = 0;
export const NODE_BOOL: i32 = 1;
export const NODE_NUM: i32 = 2;
export const NODE_STR: i32 = 3;
export const NODE_ARR: i32 = 4;
export const NODE_OBJ: i32 = 5;

const STR_BUF_CAP: i32 = 262144;
const NODE_CAP: i32 = 16384;
const ENTRY_CAP: i32 = 32768;

const STR_BUF: usize = memory.data(262144);
const NODE_KIND: usize = memory.data(16384);       // u8
const NODE_A: usize = memory.data(16384 * 4);      // i32: bool(0/1), strPtr, startEntry
const NODE_B: usize = memory.data(16384 * 4);      // i32: strLen, entryCount
const ENTRY_KPTR: usize = memory.data(32768 * 4);  // i32 (offset in STR_BUF)
const ENTRY_KLEN: usize = memory.data(32768 * 4);  // i32
const ENTRY_VAL: usize = memory.data(32768 * 4);   // i32 (node id)

// Scratch stack for sorting / merging entries without recursion allocation
const SCRATCH_KPTR: usize = memory.data(8192 * 4);
const SCRATCH_KLEN: usize = memory.data(8192 * 4);
const SCRATCH_VAL: usize = memory.data(8192 * 4);

let g_str_used: i32 = 0;
let g_node_used: i32 = 0;
let g_entry_used: i32 = 0;

export function resetJsonArena(): void {
  g_str_used = 0;
  g_node_used = 0;
  g_entry_used = 0;
}

export function getStrBufPtr(): usize {
  return STR_BUF;
}

export function getStrUsed(): i32 {
  return g_str_used;
}

export function allocBytesFromJsString(s: string): i32 {
  const len = s.length;
  const off = g_str_used;
  if (off + len > STR_BUF_CAP) unreachable();
  for (let i: i32 = 0; i < len; i++) {
    store<u8>(STR_BUF + <usize>(off + i), <u8>s.charCodeAt(i));
  }
  g_str_used = off + len;
  return off;
}

export function allocBytes(src: usize, len: i32): i32 {
  const off = g_str_used;
  if (off + len > STR_BUF_CAP) unreachable();
  if (len > 0) {
    memory.copy(STR_BUF + <usize>off, src, <usize>len);
  }
  g_str_used = off + len;
  return off;
}

@inline
export function appendOutByte(b: u8): void {
  if (g_str_used >= STR_BUF_CAP) unreachable();
  store<u8>(STR_BUF + <usize>g_str_used, b);
  g_str_used++;
}

@inline
export function appendOutSlice(off: i32, len: i32): void {
  if (g_str_used + len > STR_BUF_CAP) unreachable();
  if (len > 0) {
    memory.copy(STR_BUF + <usize>g_str_used, STR_BUF + <usize>off, <usize>len);
    g_str_used += len;
  }
}

export function allocNode(kind: i32, a: i32, b: i32): i32 {
  const id = g_node_used;
  if (id >= NODE_CAP) unreachable();
  g_node_used = id + 1;
  store<u8>(NODE_KIND + <usize>id, <u8>kind);
  store<i32>(NODE_A + <usize>(id << 2), a);
  store<i32>(NODE_B + <usize>(id << 2), b);
  return id;
}

@inline
export function nodeKind(id: i32): i32 {
  return <i32>load<u8>(NODE_KIND + <usize>id);
}

@inline
export function nodeA(id: i32): i32 {
  return load<i32>(NODE_A + <usize>(id << 2));
}

@inline
export function nodeB(id: i32): i32 {
  return load<i32>(NODE_B + <usize>(id << 2));
}

export function allocEntries(count: i32): i32 {
  const start = g_entry_used;
  if (start + count > ENTRY_CAP) unreachable();
  g_entry_used = start + count;
  return start;
}

@inline
export function getEntryKPtr(idx: i32): i32 {
  return load<i32>(ENTRY_KPTR + <usize>(idx << 2));
}

@inline
export function getEntryKLen(idx: i32): i32 {
  return load<i32>(ENTRY_KLEN + <usize>(idx << 2));
}

@inline
export function getEntryVal(idx: i32): i32 {
  return load<i32>(ENTRY_VAL + <usize>(idx << 2));
}

@inline
export function setEntry(idx: i32, kptr: i32, klen: i32, val: i32): void {
  store<i32>(ENTRY_KPTR + <usize>(idx << 2), kptr);
  store<i32>(ENTRY_KLEN + <usize>(idx << 2), klen);
  store<i32>(ENTRY_VAL + <usize>(idx << 2), val);
}

export function compareKeys(p1: i32, l1: i32, p2: i32, l2: i32): i32 {
  const minLen = l1 < l2 ? l1 : l2;
  let i: i32 = 0;
  // SIMD128 16-byte block comparison
  while (i + 16 <= minLen) {
    const v1 = v128.load(STR_BUF + <usize>(p1 + i));
    const v2 = v128.load(STR_BUF + <usize>(p2 + i));
    const eqMask = i8x16.bitmask(i8x16.eq(v1, v2));
    if (eqMask != 0xFFFF) {
      const diffIdx = ctz<i32>(~eqMask & 0xFFFF);
      const b1 = <i32>load<u8>(STR_BUF + <usize>(p1 + i + diffIdx));
      const b2 = <i32>load<u8>(STR_BUF + <usize>(p2 + i + diffIdx));
      return b1 - b2;
    }
    i += 16;
  }
  while (i < minLen) {
    const b1 = <i32>load<u8>(STR_BUF + <usize>(p1 + i));
    const b2 = <i32>load<u8>(STR_BUF + <usize>(p2 + i));
    if (b1 != b2) return b1 - b2;
    i++;
  }
  return l1 - l2;
}

// Insertion sort on small slices, or merge sort using scratch for general object key sets
export function sortAndDedupeEntries(start: i32, count: i32): i32 {
  if (count <= 1) return count;
  // Sort preserving relative order (stable) so last duplicate key wins
  for (let i: i32 = 1; i < count; i++) {
    const kp = getEntryKPtr(start + i);
    const kl = getEntryKLen(start + i);
    const kv = getEntryVal(start + i);
    let j: i32 = i - 1;
    while (j >= 0) {
      const cmp = compareKeys(getEntryKPtr(start + j), getEntryKLen(start + j), kp, kl);
      if (cmp <= 0) break;
      setEntry(start + j + 1, getEntryKPtr(start + j), getEntryKLen(start + j), getEntryVal(start + j));
      j--;
    }
    setEntry(start + j + 1, kp, kl, kv);
  }
  // Deduplicate keeping last value for identical keys
  let write: i32 = 0;
  for (let read: i32 = 0; read < count; read++) {
    const kp = getEntryKPtr(start + read);
    const kl = getEntryKLen(start + read);
    const kv = getEntryVal(start + read);
    if (write > 0 && compareKeys(getEntryKPtr(start + write - 1), getEntryKLen(start + write - 1), kp, kl) == 0) {
      setEntry(start + write - 1, kp, kl, kv);
    } else {
      setEntry(start + write, kp, kl, kv);
      write++;
    }
  }
  return write;
}

class Parser {
  base: usize;
  pos: i32;
  len: i32;

  constructor(off: i32, len: i32) {
    this.base = STR_BUF + <usize>off;
    this.pos = 0;
    this.len = len;
  }

  @inline
  peek(): i32 {
    if (this.pos >= this.len) return -1;
    return <i32>load<u8>(this.base + <usize>this.pos);
  }

  skipWs(): void {
    while (this.pos < this.len) {
      const c = load<u8>(this.base + <usize>this.pos);
      if (c == 0x20 || c == 0x0A || c == 0x0D || c == 0x09) {
        this.pos++;
      } else {
        break;
      }
    }
  }

  parseStringSlice(): i64 {
    if (this.peek() != 0x22) unreachable(); // '"'
    this.pos++;
    const start = this.pos;
    let hasEscape = false;
    while (this.pos < this.len) {
      const c = load<u8>(this.base + <usize>this.pos);
      if (c == 0x22) {
        const end = this.pos;
        this.pos++;
        if (!hasEscape) {
          const sliceLen = end - start;
          const off = allocBytes(this.base + <usize>start, sliceLen);
          return (<i64>off << 32) | <i64><u32>sliceLen;
        }
        // Unescape into STR_BUF
        const outOff = g_str_used;
        let p = start;
        while (p < end) {
          const ch = load<u8>(this.base + <usize>p);
          if (ch == 0x5C && p + 1 < end) {
            p++;
            const esc = load<u8>(this.base + <usize>p);
            if (esc == 0x6E) appendOutByte(0x0A);      // \n
            else if (esc == 0x72) appendOutByte(0x0D); // \r
            else if (esc == 0x74) appendOutByte(0x09); // \t
            else appendOutByte(esc);
            p++;
          } else {
            appendOutByte(ch);
            p++;
          }
        }
        const sliceLen = g_str_used - outOff;
        return (<i64>outOff << 32) | <i64><u32>sliceLen;
      }
      if (c == 0x5C) {
        hasEscape = true;
        this.pos += 2;
      } else {
        this.pos++;
      }
    }
    unreachable();
    return 0;
  }

  parseValue(): i32 {
    this.skipWs();
    const c = this.peek();
    if (c == 0x7B) { // '{'
      this.pos++;
      this.skipWs();
      if (this.peek() == 0x7D) {
        this.pos++;
        return allocNode(NODE_OBJ, 0, 0);
      }
      // Collect entries into temporary scratch, then commit to ENTRY table
      const tempStart = g_entry_used;
      let count: i32 = 0;
      // Reserve dynamically in a scratch slot by using recursion-safe local stack?
      // Since nested parseValue() may also allocate entries, store temporarily in SCRATCH_*?
      // Better: collect into local growable arrays? No, avoid managed allocations!
      // Instead, allocate a fixed local list? Even simpler: parse child values first, store into a stack frame?
      // Wait: if we write to ENTRY_* at tempStart, a nested object would overwrite or interleave g_entry_used!
      // Solution: use a scratch cursor stack at SCRATCH_*!
      return this.parseObjectBody(tempStart);
    }
    if (c == 0x5B) { // '['
      this.pos++;
      this.skipWs();
      if (this.peek() == 0x5D) {
        this.pos++;
        return allocNode(NODE_ARR, 0, 0);
      }
      return this.parseArrayBody();
    }
    if (c == 0x22) { // '"'
      const packed = this.parseStringSlice();
      const off = <i32>(packed >> 32);
      const len = <i32>(packed & 0xFFFFFFFF);
      return allocNode(NODE_STR, off, len);
    }
    if (c == 0x74) { // true
      this.pos += 4;
      return allocNode(NODE_BOOL, 1, 0);
    }
    if (c == 0x66) { // false
      this.pos += 5;
      return allocNode(NODE_BOOL, 0, 0);
    }
    if (c == 0x6E) { // null
      this.pos += 4;
      return allocNode(NODE_NULL, 0, 0);
    }
    // Number slice (exact textual token)
    const start = this.pos;
    while (this.pos < this.len) {
      const ch = load<u8>(this.base + <usize>this.pos);
      if ((ch >= 0x30 && ch <= 0x39) || ch == 0x2D || ch == 0x2B || ch == 0x2E || ch == 0x65 || ch == 0x45) {
        this.pos++;
      } else {
        break;
      }
    }
    const len = this.pos - start;
    if (len <= 0) unreachable();
    const off = allocBytes(this.base + <usize>start, len);
    return allocNode(NODE_NUM, off, len);
  }

  parseObjectBody(_unused: i32): i32 {
    const scratchBase = g_scratch_top;
    let count: i32 = 0;
    while (true) {
      this.skipWs();
      const kpacked = this.parseStringSlice();
      const kptr = <i32>(kpacked >> 32);
      const klen = <i32>(kpacked & 0xFFFFFFFF);
      this.skipWs();
      if (this.peek() != 0x3A) unreachable(); // ':'
      this.pos++;
      const val = this.parseValue();
      const slot = scratchBase + count;
      if (slot >= 8192) unreachable();
      store<i32>(SCRATCH_KPTR + <usize>(slot << 2), kptr);
      store<i32>(SCRATCH_KLEN + <usize>(slot << 2), klen);
      store<i32>(SCRATCH_VAL + <usize>(slot << 2), val);
      g_scratch_top = slot + 1;
      count++;
      this.skipWs();
      const next = this.peek();
      if (next == 0x2C) {
        this.pos++;
      } else if (next == 0x7D) {
        this.pos++;
        break;
      } else {
        unreachable();
      }
    }
    const entryStart = allocEntries(count);
    for (let i: i32 = 0; i < count; i++) {
      const slot = scratchBase + i;
      setEntry(
        entryStart + i,
        load<i32>(SCRATCH_KPTR + <usize>(slot << 2)),
        load<i32>(SCRATCH_KLEN + <usize>(slot << 2)),
        load<i32>(SCRATCH_VAL + <usize>(slot << 2))
      );
    }
    g_scratch_top = scratchBase;
    const uniqueCount = sortAndDedupeEntries(entryStart, count);
    return allocNode(NODE_OBJ, entryStart, uniqueCount);
  }

  parseArrayBody(): i32 {
    const scratchBase = g_scratch_top;
    let count: i32 = 0;
    while (true) {
      const val = this.parseValue();
      const slot = scratchBase + count;
      if (slot >= 8192) unreachable();
      store<i32>(SCRATCH_VAL + <usize>(slot << 2), val);
      g_scratch_top = slot + 1;
      count++;
      this.skipWs();
      const next = this.peek();
      if (next == 0x2C) {
        this.pos++;
      } else if (next == 0x5D) {
        this.pos++;
        break;
      } else {
        unreachable();
      }
    }
    const entryStart = allocEntries(count);
    for (let i: i32 = 0; i < count; i++) {
      const slot = scratchBase + i;
      setEntry(entryStart + i, 0, 0, load<i32>(SCRATCH_VAL + <usize>(slot << 2)));
    }
    g_scratch_top = scratchBase;
    return allocNode(NODE_ARR, entryStart, count);
  }
}

let g_scratch_top: i32 = 0;

export function getScratchTop(): i32 {
  return g_scratch_top;
}

export function setScratchTop(v: i32): void {
  g_scratch_top = v;
}

export function pushScratchEntry(kptr: i32, klen: i32, val: i32): void {
  const slot = g_scratch_top;
  if (slot >= 8192) unreachable();
  store<i32>(SCRATCH_KPTR + <usize>(slot << 2), kptr);
  store<i32>(SCRATCH_KLEN + <usize>(slot << 2), klen);
  store<i32>(SCRATCH_VAL + <usize>(slot << 2), val);
  g_scratch_top = slot + 1;
}

export function commitScratchEntries(base: i32, count: i32): i32 {
  const entryStart = allocEntries(count);
  if (count > 0) {
    memory.copy(ENTRY_KPTR + <usize>(entryStart << 2), SCRATCH_KPTR + <usize>(base << 2), <usize>(count << 2));
    memory.copy(ENTRY_KLEN + <usize>(entryStart << 2), SCRATCH_KLEN + <usize>(base << 2), <usize>(count << 2));
    memory.copy(ENTRY_VAL + <usize>(entryStart << 2), SCRATCH_VAL + <usize>(base << 2), <usize>(count << 2));
  }
  g_scratch_top = base;
  return entryStart;
}

export function parseJson(text: string): i32 {
  const off = allocBytesFromJsString(text);
  const p = new Parser(off, text.length);
  return p.parseValue();
}

function appendJsonString(off: i32, len: i32): void {
  appendOutByte(0x22); // '"'
  for (let i: i32 = 0; i < len; i++) {
    const ch = load<u8>(STR_BUF + <usize>(off + i));
    if (ch == 0x22) {
      appendOutByte(0x5C);
      appendOutByte(0x22);
    } else if (ch == 0x5C) {
      appendOutByte(0x5C);
      appendOutByte(0x5C);
    } else if (ch == 0x0A) {
      appendOutByte(0x5C);
      appendOutByte(0x6E);
    } else if (ch == 0x0D) {
      appendOutByte(0x5C);
      appendOutByte(0x72);
    } else if (ch == 0x09) {
      appendOutByte(0x5C);
      appendOutByte(0x74);
    } else {
      appendOutByte(ch);
    }
  }
  appendOutByte(0x22);
}

function serializeIntoBuf(id: i32): void {
  const k = nodeKind(id);
  if (k == NODE_NULL) {
    appendOutByte(0x6E); appendOutByte(0x75); appendOutByte(0x6C); appendOutByte(0x6C);
  } else if (k == NODE_BOOL) {
    if (nodeA(id) != 0) {
      appendOutByte(0x74); appendOutByte(0x72); appendOutByte(0x75); appendOutByte(0x65);
    } else {
      appendOutByte(0x66); appendOutByte(0x61); appendOutByte(0x6C); appendOutByte(0x73); appendOutByte(0x65);
    }
  } else if (k == NODE_NUM) {
    appendOutSlice(nodeA(id), nodeB(id));
  } else if (k == NODE_STR) {
    appendJsonString(nodeA(id), nodeB(id));
  } else if (k == NODE_ARR) {
    appendOutByte(0x5B);
    const start = nodeA(id);
    const count = nodeB(id);
    for (let i: i32 = 0; i < count; i++) {
      if (i > 0) appendOutByte(0x2C);
      serializeIntoBuf(getEntryVal(start + i));
    }
    appendOutByte(0x5D);
  } else if (k == NODE_OBJ) {
    appendOutByte(0x7B);
    const start = nodeA(id);
    const count = nodeB(id);
    for (let i: i32 = 0; i < count; i++) {
      if (i > 0) appendOutByte(0x2C);
      appendJsonString(getEntryKPtr(start + i), getEntryKLen(start + i));
      appendOutByte(0x3A);
      serializeIntoBuf(getEntryVal(start + i));
    }
    appendOutByte(0x7D);
  }
}

export function serializeCanonical(id: i32): i64 {
  const start = g_str_used;
  serializeIntoBuf(id);
  const len = g_str_used - start;
  return (<i64>start << 32) | <i64><u32>len;
}

export function hashBytesFnv64(h: u64, off: i32, len: i32): u64 {
  let x = h;
  for (let i: i32 = 0; i < len; i++) {
    x ^= <u64>load<u8>(STR_BUF + <usize>(off + i));
    x *= 1099511628211;
  }
  return x;
}

export function hashTreeStructure(h: u64, id: i32): u64 {
  let x = h;
  const k = nodeKind(id);
  x ^= <u64>(k + 1);
  x *= 1099511628211;
  if (k == NODE_BOOL) {
    x ^= <u64>(nodeA(id) + 17);
    x *= 1099511628211;
  } else if (k == NODE_NUM || k == NODE_STR) {
    x = hashBytesFnv64(x, nodeA(id), nodeB(id));
  } else if (k == NODE_ARR) {
    const start = nodeA(id);
    const count = nodeB(id);
    x ^= <u64>count;
    x *= 1099511628211;
    for (let i: i32 = 0; i < count; i++) {
      x = hashTreeStructure(x, getEntryVal(start + i));
    }
  } else if (k == NODE_OBJ) {
    const start = nodeA(id);
    const count = nodeB(id);
    x ^= <u64>count;
    x *= 1099511628211;
    for (let i: i32 = 0; i < count; i++) {
      x = hashBytesFnv64(x, getEntryKPtr(start + i), getEntryKLen(start + i));
      x = hashTreeStructure(x, getEntryVal(start + i));
    }
  }
  return x;
}
