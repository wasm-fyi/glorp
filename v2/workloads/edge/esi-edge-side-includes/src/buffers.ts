// Static memory arenas for zero-allocation, idempotent ESI parsing & stitching

export const NODE_ROOT: i32 = 0;
export const NODE_TEXT: i32 = 1;
export const NODE_INCLUDE: i32 = 2;
export const NODE_CHOOSE: i32 = 3;
export const NODE_WHEN: i32 = 4;
export const NODE_OTHERWISE: i32 = 5;
export const NODE_TRY: i32 = 6;
export const NODE_ATTEMPT: i32 = 7;
export const NODE_EXCEPT: i32 = 8;
export const NODE_REMOVE: i32 = 9;
export const NODE_VARS: i32 = 10;
export const NODE_INLINE: i32 = 11;

export const MAX_NODES: i32 = 512;
export const NODE_STRIDE: i32 = 10; // i32 fields per AST node
// Fields: [0]=kind, [1]=s0, [2]=e0, [3]=s1, [4]=e1, [5]=s2, [6]=e2, [7]=flags, [8]=firstChild, [9]=nextSibling

export const SRC_BUF_CAP: i32 = 32768;
export const OUT_BUF_CAP: i32 = 32768;
export const FRAG_BUF_CAP: i32 = 16384;
export const TEMP_BUF_CAP: i32 = 4096;

export const MAX_FRAGS: i32 = 24;
export const MAX_KV: i32 = 32;

export const srcBuf: usize = memory.data(SRC_BUF_CAP);
export const outBuf: usize = memory.data(OUT_BUF_CAP);
export const fragBuf: usize = memory.data(FRAG_BUF_CAP);
export const tempBuf: usize = memory.data(TEMP_BUF_CAP);
export const tempBuf2: usize = memory.data(TEMP_BUF_CAP);

// AST node table: MAX_NODES * NODE_STRIDE * 4 bytes
export const astMem: usize = memory.data(512 * 10 * 4);

// Fragment table: [keyOff, keyLen, bodyOff, bodyLen, status, ttl] (6 * i32)
export const fragMeta: usize = memory.data(24 * 6 * 4);

// KV store for request context: [kind, keyOff, keyLen, valOff, valLen] (5 * i32)
export const kvMeta: usize = memory.data(32 * 5 * 4);
export const kvArena: usize = memory.data(4096);

export const KV_COOKIE: i32 = 1;
export const KV_HEADER: i32 = 2;
export const KV_QUERY: i32 = 3;
export const KV_BUILTIN: i32 = 4;

export let srcLen: i32 = 0;
export let outLen: i32 = 0;
export let fragArenaUsed: i32 = 0;
export let fragCount: i32 = 0;
export let kvArenaUsed: i32 = 0;
export let kvCount: i32 = 0;
export let nodeCount: i32 = 0;

export function resetAllArenas(): void {
  srcLen = 0;
  outLen = 0;
  fragArenaUsed = 0;
  fragCount = 0;
  kvArenaUsed = 0;
  kvCount = 0;
  nodeCount = 0;
  memory.fill(astMem, 0, <usize>(MAX_NODES * NODE_STRIDE * 4));
}

export function resetParseAndOut(): void {
  outLen = 0;
  nodeCount = 0;
}

export function rollbackOut(saved: i32): void {
  if (saved >= 0 && saved <= outLen) {
    outLen = saved;
  }
}

export function setSrcFromString(s: string): i32 {
  const n = s.length;
  const copyLen = n < SRC_BUF_CAP ? n : SRC_BUF_CAP;
  for (let i = 0; i < copyLen; i++) {
    store<u8>(srcBuf + <usize>i, <u8>s.charCodeAt(i));
  }
  srcLen = copyLen;
  return copyLen;
}

export function appendSrcSlice(ptr: usize, len: i32): i32 {
  const avail = SRC_BUF_CAP - srcLen;
  const n = len < avail ? len : avail;
  if (n > 0) {
    memory.copy(srcBuf + <usize>srcLen, ptr, <usize>n);
    srcLen += n;
  }
  return n;
}

export function emitOutBytes(ptr: usize, len: i32): void {
  if (len <= 0) return;
  const avail = OUT_BUF_CAP - outLen;
  const n = len < avail ? len : avail;
  if (n > 0) {
    memory.copy(outBuf + <usize>outLen, ptr, <usize>n);
    outLen += n;
  }
}

export function emitOutByte(b: u8): void {
  if (outLen < OUT_BUF_CAP) {
    store<u8>(outBuf + <usize>outLen, b);
    outLen++;
  }
}

export function setNodeField(idx: i32, field: i32, val: i32): void {
  store<i32>(astMem + <usize>((idx * NODE_STRIDE + field) << 2), val);
}

export function getNodeField(idx: i32, field: i32): i32 {
  return load<i32>(astMem + <usize>((idx * NODE_STRIDE + field) << 2));
}

export function allocNode(kind: i32): i32 {
  if (nodeCount >= MAX_NODES) return -1;
  const idx = nodeCount++;
  const base = astMem + <usize>((idx * NODE_STRIDE) << 2);
  memory.fill(base, 0, <usize>(NODE_STRIDE * 4));
  store<i32>(base, kind);
  store<i32>(base + 32, -1); // firstChild
  store<i32>(base + 36, -1); // nextSibling
  return idx;
}

export function appendChild(parent: i32, child: i32): void {
  if (parent < 0 || child < 0) return;
  const first = getNodeField(parent, 8);
  if (first < 0) {
    setNodeField(parent, 8, child);
  } else {
    let cur = first;
    while (true) {
      const nxt = getNodeField(cur, 9);
      if (nxt < 0) {
        setNodeField(cur, 9, child);
        break;
      }
      cur = nxt;
    }
  }
}

export function bytesEqual(p1: usize, l1: i32, p2: usize, l2: i32): bool {
  if (l1 != l2) return false;
  for (let i = 0; i < l1; i++) {
    if (load<u8>(p1 + <usize>i) != load<u8>(p2 + <usize>i)) return false;
  }
  return true;
}

export function bytesEqualCI(p1: usize, l1: i32, p2: usize, l2: i32): bool {
  if (l1 != l2) return false;
  for (let i = 0; i < l1; i++) {
    let a = load<u8>(p1 + <usize>i);
    let b = load<u8>(p2 + <usize>i);
    if (a >= 65 && a <= 90) a += 32;
    if (b >= 65 && b <= 90) b += 32;
    if (a != b) return false;
  }
  return true;
}

export function writeAsciiToBuf(buf: usize, s: string): i32 {
  const n = s.length;
  for (let i = 0; i < n; i++) {
    store<u8>(buf + <usize>i, <u8>s.charCodeAt(i));
  }
  return n;
}

export function registerFragment(key: string, body: string, status: i32, ttl: i32): void {
  if (fragCount >= MAX_FRAGS) return;
  const kl = key.length;
  const bl = body.length;
  if (fragArenaUsed + kl + bl > FRAG_BUF_CAP) return;

  const kOff = fragArenaUsed;
  for (let i = 0; i < kl; i++) {
    store<u8>(fragBuf + <usize>(kOff + i), <u8>key.charCodeAt(i));
  }
  fragArenaUsed += kl;

  const bOff = fragArenaUsed;
  for (let i = 0; i < bl; i++) {
    store<u8>(fragBuf + <usize>(bOff + i), <u8>body.charCodeAt(i));
  }
  fragArenaUsed += bl;

  const meta = fragMeta + <usize>(fragCount * 24);
  store<i32>(meta + 0, kOff);
  store<i32>(meta + 4, kl);
  store<i32>(meta + 8, bOff);
  store<i32>(meta + 12, bl);
  store<i32>(meta + 16, status);
  store<i32>(meta + 20, ttl);
  fragCount++;
}

export function registerInlineFragment(keyPtr: usize, keyLen: i32, bodyPtr: usize, bodyLen: i32): void {
  if (fragCount >= MAX_FRAGS) return;
  if (fragArenaUsed + keyLen + bodyLen > FRAG_BUF_CAP) return;
  const kOff = fragArenaUsed;
  memory.copy(fragBuf + <usize>kOff, keyPtr, <usize>keyLen);
  fragArenaUsed += keyLen;
  const bOff = fragArenaUsed;
  memory.copy(fragBuf + <usize>bOff, bodyPtr, <usize>bodyLen);
  fragArenaUsed += bodyLen;

  const meta = fragMeta + <usize>(fragCount * 24);
  store<i32>(meta + 0, kOff);
  store<i32>(meta + 4, keyLen);
  store<i32>(meta + 8, bOff);
  store<i32>(meta + 12, bodyLen);
  store<i32>(meta + 16, 200);
  store<i32>(meta + 20, 60);
  fragCount++;
}

export function findFragment(urlPtr: usize, urlLen: i32): i32 {
  for (let i = fragCount - 1; i >= 0; i--) {
    const meta = fragMeta + <usize>(i * 24);
    const kOff = load<i32>(meta);
    const kLen = load<i32>(meta + 4);
    if (bytesEqual(fragBuf + <usize>kOff, kLen, urlPtr, urlLen)) {
      return i;
    }
  }
  return -1;
}

export function resetKV(): void {
  kvArenaUsed = 0;
  kvCount = 0;
}

export function setKV(kind: i32, key: string, val: string): void {
  if (kvCount >= MAX_KV) return;
  const kl = key.length;
  const vl = val.length;
  if (kvArenaUsed + kl + vl > 4096) return;

  const kOff = kvArenaUsed;
  for (let i = 0; i < kl; i++) store<u8>(kvArena + <usize>(kOff + i), <u8>key.charCodeAt(i));
  kvArenaUsed += kl;

  const vOff = kvArenaUsed;
  for (let i = 0; i < vl; i++) store<u8>(kvArena + <usize>(vOff + i), <u8>val.charCodeAt(i));
  kvArenaUsed += vl;

  const meta = kvMeta + <usize>(kvCount * 20);
  store<i32>(meta + 0, kind);
  store<i32>(meta + 4, kOff);
  store<i32>(meta + 8, kl);
  store<i32>(meta + 12, vOff);
  store<i32>(meta + 16, vl);
  kvCount++;
}

export function lookupKV(kind: i32, keyPtr: usize, keyLen: i32): i32 {
  for (let i = kvCount - 1; i >= 0; i--) {
    const meta = kvMeta + <usize>(i * 20);
    if (load<i32>(meta) != kind) continue;
    const kOff = load<i32>(meta + 4);
    const kLen = load<i32>(meta + 8);
    if (bytesEqual(kvArena + <usize>kOff, kLen, keyPtr, keyLen)) {
      return i;
    }
  }
  return -1;
}
