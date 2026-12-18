// Typed-Netstring (TNetstring) AST pool, stack-based encoder, and delimiter-stack parser.
// Tags: ',' bytes/string, '#' i64, '^' fixed-decimal float, '!' bool, '~' null, ']' list, '}' dict.

import {
  copyBytes, bytesEqual, writeAsciiUint, writeAsciiI64, writeFixedDecimal,
  parseLengthPrefix, parseAsciiI64, parseFixedDecimal
} from "./mem";

export const TAG_BYTES: u8 = 44; // ','
export const TAG_INT:   u8 = 35; // '#'
export const TAG_FLOAT: u8 = 94; // '^'
export const TAG_BOOL:  u8 = 33; // '!'
export const TAG_NULL:  u8 = 126; // '~'
export const TAG_LIST:  u8 = 93; // ']'
export const TAG_DICT:  u8 = 125; // '}'

// Node layout (24 bytes per node):
// 0: kind (u8)
// 1: boolVal (u8)
// 4: intVal (i64, also stores scaled float for TAG_FLOAT) -> offset 8 (8-byte aligned)
// 4: dataOff (i32) -> offset 4
// 16: dataLen (i32) / firstChild (i32)
// 20: nextSibling (i32)
const NODE_STRIDE: i32 = 24;
const MAX_NODES: i32 = 1024;
const BYTE_POOL_CAP: i32 = 65536;
const STACK_CAP: i32 = 64;

const NODE_POOL_A: usize = memory.data(MAX_NODES * NODE_STRIDE);
const NODE_POOL_B: usize = memory.data(MAX_NODES * NODE_STRIDE);
const BYTE_POOL_A: usize = memory.data(BYTE_POOL_CAP);
const BYTE_POOL_B: usize = memory.data(BYTE_POOL_CAP);

// Encode/decode stacks
const ENC_STACK: usize = memory.data(STACK_CAP * 16); // [nodeIdx, state, bodyStart, ... ]
const DEC_STACK: usize = memory.data(STACK_CAP * 16); // [parentIdx, endOffset, count, lastChild]
const TMP_I32:   usize = memory.data(16);
const TMP_I64:   usize = memory.data(16);
const REV_BUF:   usize = memory.data(65536);

export class TNetArena {
  nodes: usize;
  bytes: usize;
  nodeCount: i32;
  bytePos: i32;

  constructor(nodes: usize, bytes: usize) {
    this.nodes = nodes;
    this.bytes = bytes;
    this.nodeCount = 0;
    this.bytePos = 0;
  }

  reset(): void {
    this.nodeCount = 0;
    this.bytePos = 0;
  }

  private allocNode(kind: u8): i32 {
    if (this.nodeCount >= MAX_NODES) return -1;
    const idx: i32 = this.nodeCount++;
    const p: usize = this.nodes + <usize>(idx * NODE_STRIDE);
    store<u8>(p, kind);
    store<u8>(p + 1, 0);
    store<i32>(p + 4, 0);
    store<i64>(p + 8, 0);
    store<i32>(p + 16, -1); // firstChild / dataLen
    store<i32>(p + 20, -1); // nextSibling
    return idx;
  }

  newNull(): i32 { return this.allocNode(TAG_NULL); }

  newBool(v: bool): i32 {
    const idx: i32 = this.allocNode(TAG_BOOL);
    if (idx >= 0) store<u8>(this.nodes + <usize>(idx * NODE_STRIDE) + 1, v ? 1 : 0);
    return idx;
  }

  newInt(v: i64): i32 {
    const idx: i32 = this.allocNode(TAG_INT);
    if (idx >= 0) store<i64>(this.nodes + <usize>(idx * NODE_STRIDE) + 8, v);
    return idx;
  }

  newFloatScaled(micros: i64): i32 {
    const idx: i32 = this.allocNode(TAG_FLOAT);
    if (idx >= 0) store<i64>(this.nodes + <usize>(idx * NODE_STRIDE) + 8, micros);
    return idx;
  }

  newBytes(src: usize, len: i32): i32 {
    if (len < 0 || this.bytePos + len > BYTE_POOL_CAP) return -1;
    const idx: i32 = this.allocNode(TAG_BYTES);
    if (idx < 0) return -1;
    const off: i32 = this.bytePos;
    copyBytes(this.bytes + <usize>off, src, len);
    this.bytePos += len;
    const p: usize = this.nodes + <usize>(idx * NODE_STRIDE);
    store<i32>(p + 4, off);
    store<i32>(p + 16, len);
    return idx;
  }

  newContainer(kind: u8): i32 {
    const idx: i32 = this.allocNode(kind);
    if (idx >= 0) {
      const p: usize = this.nodes + <usize>(idx * NODE_STRIDE);
      store<i32>(p + 4, 0);   // child count
      store<i32>(p + 16, -1); // firstChild
    }
    return idx;
  }

  appendChild(parentIdx: i32, childIdx: i32): bool {
    if (parentIdx < 0 || childIdx < 0) return false;
    const pp: usize = this.nodes + <usize>(parentIdx * NODE_STRIDE);
    const first: i32 = load<i32>(pp + 16);
    if (first < 0) {
      store<i32>(pp + 16, childIdx);
    } else {
      let cur: i32 = first;
      while (true) {
        const cp: usize = this.nodes + <usize>(cur * NODE_STRIDE);
        const nxt: i32 = load<i32>(cp + 20);
        if (nxt < 0) {
          store<i32>(cp + 20, childIdx);
          break;
        }
        cur = nxt;
      }
    }
    store<i32>(pp + 4, load<i32>(pp + 4) + 1);
    return true;
  }

  kindOf(idx: i32): u8 { return load<u8>(this.nodes + <usize>(idx * NODE_STRIDE)); }
  boolOf(idx: i32): u8 { return load<u8>(this.nodes + <usize>(idx * NODE_STRIDE) + 1); }
  intOf(idx: i32): i64 { return load<i64>(this.nodes + <usize>(idx * NODE_STRIDE) + 8); }
  offOf(idx: i32): i32 { return load<i32>(this.nodes + <usize>(idx * NODE_STRIDE) + 4); }
  lenOrChildOf(idx: i32): i32 { return load<i32>(this.nodes + <usize>(idx * NODE_STRIDE) + 16); }
  nextOf(idx: i32): i32 { return load<i32>(this.nodes + <usize>(idx * NODE_STRIDE) + 20); }
}

export const ARENA_A = new TNetArena(NODE_POOL_A, BYTE_POOL_A);
export const ARENA_B = new TNetArena(NODE_POOL_B, BYTE_POOL_B);

function writeFramedPayload(out: usize, pos: i32, cap: i32, body: usize, bodyLen: i32, tag: u8): i32 {
  let p: i32 = writeAsciiUint(out, pos, cap, <u32>bodyLen);
  if (p < 0 || p + 1 + bodyLen + 1 > cap) return -1;
  store<u8>(out + <usize>p, 58); // ':'
  p++;
  copyBytes(out + <usize>p, body, bodyLen);
  p += bodyLen;
  store<u8>(out + <usize>p, tag);
  return p + 1;
}

// Encodes AST backwards into REV_BUF, then copies forward to out[pos..].
// Reverse encoding writes child payloads naturally and computes exact container lengths in O(n) single pass!
function revWriteU8(revPos: i32, b: u8): i32 {
  if (revPos <= 0) return -1;
  const np: i32 = revPos - 1;
  store<u8>(REV_BUF + <usize>np, b);
  return np;
}

function revWriteBytes(revPos: i32, src: usize, len: i32): i32 {
  if (revPos < len) return -1;
  const np: i32 = revPos - len;
  copyBytes(REV_BUF + <usize>np, src, len);
  return np;
}

function revWriteLenColon(revPos: i32, len: i32): i32 {
  let rp: i32 = revWriteU8(revPos, 58); // ':'
  if (rp < 0) return -1;
  let x: u32 = <u32>len;
  do {
    rp = revWriteU8(rp, <u8>(48 + (x % 10)));
    if (rp < 0) return -1;
    x /= 10;
  } while (x > 0);
  return rp;
}

const SCALAR_TMP: usize = memory.data(64);
const CHILD_REV:  usize = memory.data(1024 * 4);

// Iterative post-order / reverse-buffer TNetstring encoder.
export function tnetEncode(arena: TNetArena, rootIdx: i32, out: usize, pos: i32, cap: i32): i32 {
  let sp: i32 = 0;
  let rp: i32 = 65536;

  // Stack entry: [nodeIdx, phase (0=enter, 1=exit), endRevPos]
  store<i32>(ENC_STACK, rootIdx);
  store<i32>(ENC_STACK + 4, 0);
  store<i32>(ENC_STACK + 8, rp);
  sp = 1;

  while (sp > 0) {
    const base: usize = ENC_STACK + <usize>((sp - 1) * 16);
    const idx: i32 = load<i32>(base);
    const phase: i32 = load<i32>(base + 4);
    const kind: u8 = arena.kindOf(idx);

    if (kind == TAG_LIST || kind == TAG_DICT) {
      if (phase == 0) {
        // Record end position (before writing closing tag) so payload length = endPos - rp
        rp = revWriteU8(rp, kind);
        if (rp < 0) return -1;
        store<i32>(base + 4, 1);
        store<i32>(base + 8, rp);

        // Push children in forward order so last child is popped and written first (reverse buffer!)
        let child: i32 = arena.lenOrChildOf(idx);
        let ccount: i32 = 0;
        while (child >= 0) {
          if (ccount >= 1024) return -1;
          store<i32>(CHILD_REV + <usize>(ccount * 4), child);
          ccount++;
          child = arena.nextOf(child);
        }
        for (let i: i32 = 0; i < ccount; i++) {
          if (sp >= STACK_CAP) return -1;
          const sbase: usize = ENC_STACK + <usize>(sp * 16);
          store<i32>(sbase, load<i32>(CHILD_REV + <usize>(i * 4)));
          store<i32>(sbase + 4, 0);
          store<i32>(sbase + 8, 0);
          sp++;
        }
      } else {
        const endPos: i32 = load<i32>(base + 8);
        const bodyLen: i32 = endPos - rp;
        rp = revWriteLenColon(rp, bodyLen);
        if (rp < 0) return -1;
        sp--;
      }
      continue;
    }

    // Scalar leaf
    sp--;
    let slen: i32 = 0;
    if (kind == TAG_NULL) {
      slen = 0;
    } else if (kind == TAG_BOOL) {
      if (arena.boolOf(idx) != 0) {
        store<u8>(SCALAR_TMP, 116); store<u8>(SCALAR_TMP + 1, 114); store<u8>(SCALAR_TMP + 2, 117); store<u8>(SCALAR_TMP + 3, 101);
        slen = 4;
      } else {
        store<u8>(SCALAR_TMP, 102); store<u8>(SCALAR_TMP + 1, 97); store<u8>(SCALAR_TMP + 2, 108); store<u8>(SCALAR_TMP + 3, 115); store<u8>(SCALAR_TMP + 4, 101);
        slen = 5;
      }
    } else if (kind == TAG_INT) {
      slen = writeAsciiI64(SCALAR_TMP, 0, 64, arena.intOf(idx));
      if (slen < 0) return -1;
    } else if (kind == TAG_FLOAT) {
      slen = writeFixedDecimal(SCALAR_TMP, 0, 64, arena.intOf(idx));
      if (slen < 0) return -1;
    } else if (kind == TAG_BYTES) {
      const blen: i32 = arena.lenOrChildOf(idx);
      const boff: i32 = arena.offOf(idx);
      rp = revWriteU8(rp, TAG_BYTES);
      rp = revWriteBytes(rp, arena.bytes + <usize>boff, blen);
      rp = revWriteLenColon(rp, blen);
      if (rp < 0) return -1;
      continue;
    } else {
      return -1;
    }

    rp = revWriteU8(rp, kind);
    rp = revWriteBytes(rp, SCALAR_TMP, slen);
    rp = revWriteLenColon(rp, slen);
    if (rp < 0) return -1;
  }

  const totalLen: i32 = 65536 - rp;
  if (pos + totalLen > cap) return -1;
  copyBytes(out + <usize>pos, REV_BUF + <usize>rp, totalLen);
  return pos + totalLen;
}

// Iterative delimiter-stack TNetstring decoder.
// Returns root node index in arena, and writes consumed byte count to outConsumed. Returns -1 on error.
export function tnetDecode(arena: TNetArena, wire: usize, start: i32, end: i32, outConsumed: usize): i32 {
  let sp: i32 = 0;
  let pos: i32 = start;
  let rootIdx: i32 = -1;

  while (true) {
    // Check if current container frame has reached its exact end offset
    while (sp > 0) {
      const topBase: usize = DEC_STACK + <usize>((sp - 1) * 16);
      const frameEnd: i32 = load<i32>(topBase + 4);
      if (pos > frameEnd) return -1;
      if (pos == frameEnd) {
        const parentIdx: i32 = load<i32>(topBase);
        const elemCount: i32 = load<i32>(topBase + 8);
        if (arena.kindOf(parentIdx) == TAG_DICT && (elemCount & 1) != 0) {
          return -1; // odd number of items in dict
        }
        pos++; // skip closing ']' or '}'
        sp--;
        if (sp == 0) {
          store<i32>(outConsumed, pos - start);
          return rootIdx;
        }
      } else {
        break;
      }
    }

    const len: i32 = parseLengthPrefix(wire, pos, end, TMP_I32);
    if (len < 0) return -1;
    const pstart: i32 = load<i32>(TMP_I32);
    if (pstart + len >= end) return -1;
    const tag: u8 = load<u8>(wire + <usize>(pstart + len));
    const pend: i32 = pstart + len;

    // Validate container bounds
    if (sp > 0) {
      const topBase: usize = DEC_STACK + <usize>((sp - 1) * 16);
      if (pend + 1 > load<i32>(topBase + 4)) return -1;
    }

    let nodeIdx: i32 = -1;
    if (tag == TAG_BYTES) {
      nodeIdx = arena.newBytes(wire + <usize>pstart, len);
      pos = pend + 1;
    } else if (tag == TAG_INT) {
      if (!parseAsciiI64(wire, pstart, pend, TMP_I64)) return -1;
      nodeIdx = arena.newInt(load<i64>(TMP_I64));
      pos = pend + 1;
    } else if (tag == TAG_FLOAT) {
      if (!parseFixedDecimal(wire, pstart, pend, TMP_I64)) return -1;
      nodeIdx = arena.newFloatScaled(load<i64>(TMP_I64));
      pos = pend + 1;
    } else if (tag == TAG_BOOL) {
      if (len == 4 && load<u8>(wire + <usize>pstart) == 116 && load<u8>(wire + <usize>(pstart + 1)) == 114 &&
          load<u8>(wire + <usize>(pstart + 2)) == 117 && load<u8>(wire + <usize>(pstart + 3)) == 101) {
        nodeIdx = arena.newBool(true);
      } else if (len == 5 && load<u8>(wire + <usize>pstart) == 102 && load<u8>(wire + <usize>(pstart + 1)) == 97 &&
                 load<u8>(wire + <usize>(pstart + 2)) == 108 && load<u8>(wire + <usize>(pstart + 3)) == 115 &&
                 load<u8>(wire + <usize>(pstart + 4)) == 101) {
        nodeIdx = arena.newBool(false);
      } else {
        return -1;
      }
      pos = pend + 1;
    } else if (tag == TAG_NULL) {
      if (len != 0) return -1;
      nodeIdx = arena.newNull();
      pos = pend + 1;
    } else if (tag == TAG_LIST || tag == TAG_DICT) {
      nodeIdx = arena.newContainer(tag);
      pos = pstart; // enter container body
    } else {
      return -1;
    }

    if (nodeIdx < 0) return -1;

    if (sp > 0) {
      const topBase: usize = DEC_STACK + <usize>((sp - 1) * 16);
      const parentIdx: i32 = load<i32>(topBase);
      const elemCount: i32 = load<i32>(topBase + 8);
      // TNetstring dict keys (even indices) MUST be byte strings (',')
      if (arena.kindOf(parentIdx) == TAG_DICT && (elemCount & 1) == 0 && tag != TAG_BYTES) {
        return -1;
      }
      if (!arena.appendChild(parentIdx, nodeIdx)) return -1;
      store<i32>(topBase + 8, elemCount + 1);
    } else {
      rootIdx = nodeIdx;
    }

    if (tag == TAG_LIST || tag == TAG_DICT) {
      if (sp >= STACK_CAP) return -1;
      const newBase: usize = DEC_STACK + <usize>(sp * 16);
      store<i32>(newBase, nodeIdx);
      store<i32>(newBase + 4, pend); // frameEnd is where ']' / '}' resides
      store<i32>(newBase + 8, 0);
      sp++;
    } else if (sp == 0) {
      store<i32>(outConsumed, pos - start);
      return rootIdx;
    }
  }
  return -1;
}

const EQ_STACK: usize = memory.data(STACK_CAP * 8);

export function tnetNodesEqual(a: TNetArena, idxA: i32, b: TNetArena, idxB: i32): bool {
  let sp: i32 = 0;
  store<i32>(EQ_STACK, idxA);
  store<i32>(EQ_STACK + 4, idxB);
  sp = 1;

  while (sp > 0) {
    sp--;
    const na: i32 = load<i32>(EQ_STACK + <usize>(sp * 8));
    const nb: i32 = load<i32>(EQ_STACK + <usize>(sp * 8 + 4));
    const ka: u8 = a.kindOf(na);
    const kb: u8 = b.kindOf(nb);
    if (ka != kb) return false;
    if (ka == TAG_NULL) continue;
    if (ka == TAG_BOOL) {
      if (a.boolOf(na) != b.boolOf(nb)) return false;
    } else if (ka == TAG_INT || ka == TAG_FLOAT) {
      if (a.intOf(na) != b.intOf(nb)) return false;
    } else if (ka == TAG_BYTES) {
      const la: i32 = a.lenOrChildOf(na);
      const lb: i32 = b.lenOrChildOf(nb);
      if (la != lb) return false;
      if (!bytesEqual(a.bytes + <usize>a.offOf(na), b.bytes + <usize>b.offOf(nb), la)) return false;
    } else if (ka == TAG_LIST || ka == TAG_DICT) {
      if (a.offOf(na) != b.offOf(nb)) return false; // child count
      let ca: i32 = a.lenOrChildOf(na);
      let cb: i32 = b.lenOrChildOf(nb);
      while (ca >= 0 && cb >= 0) {
        if (sp >= STACK_CAP) return false;
        store<i32>(EQ_STACK + <usize>(sp * 8), ca);
        store<i32>(EQ_STACK + <usize>(sp * 8 + 4), cb);
        sp++;
        ca = a.nextOf(ca);
        cb = b.nextOf(cb);
      }
      if (ca != -1 || cb != -1) return false;
    } else {
      return false;
    }
  }
  return true;
}

// Keep writeFramedPayload referenced or exported if needed
export function encodeSingleStringFrame(src: usize, len: i32, out: usize, pos: i32, cap: i32): i32 {
  return writeFramedPayload(out, pos, cap, src, len, TAG_BYTES);
}
