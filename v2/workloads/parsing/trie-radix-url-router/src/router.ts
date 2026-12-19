export const METHOD_GET: u32 = 0;
export const METHOD_POST: u32 = 1;
export const METHOD_PUT: u32 = 2;
export const METHOD_DELETE: u32 = 3;
export const METHOD_PATCH: u32 = 4;
export const NUM_METHODS: u32 = 5;

export const KIND_STATIC: u8 = 0;
export const KIND_PARAM: u8 = 1;
export const KIND_CATCHALL: u8 = 2;

const MAX_NODES: i32 = 512;
const MAX_EDGES: i32 = 1024;
const LABEL_POOL_CAP: i32 = 16384;
const MAX_PARAMS: i32 = 16;

// Static arena storage for zero-allocation matching & idempotent resets
const nodeKind = new StaticArray<u8>(MAX_NODES);
const nodeLabelOff = new StaticArray<i32>(MAX_NODES);
const nodeLabelLen = new StaticArray<i32>(MAX_NODES);
const nodeChildStart = new StaticArray<i32>(MAX_NODES);
const nodeChildCount = new StaticArray<i32>(MAX_NODES);
const nodeHasParam = new StaticArray<i32>(MAX_NODES);     // -1 or node index
const nodeHasCatchall = new StaticArray<i32>(MAX_NODES);  // -1 or node index
const nodeHandler = new StaticArray<i32>(MAX_NODES * (NUM_METHODS as i32)); // -1 or handlerId

// Child edge list (sorted by static prefix byte)
const edgeNext = new StaticArray<i32>(MAX_EDGES);
const edgeTarget = new StaticArray<i32>(MAX_EDGES);
const edgeFirstByte = new StaticArray<u8>(MAX_EDGES);

const labelPool = new StaticArray<u8>(LABEL_POOL_CAP);

// Scratch path & output params buffer (zero allocations on match)
const pathBuf = new StaticArray<u8>(512);
export const outParamKeyOff = new StaticArray<i32>(MAX_PARAMS);
export const outParamKeyLen = new StaticArray<i32>(MAX_PARAMS);
export const outParamValOff = new StaticArray<i32>(MAX_PARAMS);
export const outParamValLen = new StaticArray<i32>(MAX_PARAMS);
export let outParamCount: i32 = 0;
export let outHandlerId: i32 = -1;

let numNodes: i32 = 0;
let numEdges: i32 = 0;
let labelPoolLen: i32 = 0;
export let totalSplits: i32 = 0;

// Handler dispatch table (exercises Wasm indirect call / reference-types table)
export type RouteHandlerFn = (routeId: u32, paramCount: i32) => u64;
const handlerTable = new StaticArray<RouteHandlerFn>(8);

function handlerStatic(routeId: u32, paramCount: i32): u64 {
  return (<u64>routeId * 0x9e3779b97f4a7c15) ^ (<u64>paramCount + 1);
}

function handlerResource(routeId: u32, paramCount: i32): u64 {
  return (<u64>routeId * 0xbf58476d1ce4e5b9) ^ (<u64>paramCount * 0x100000001b3);
}

function handlerNested(routeId: u32, paramCount: i32): u64 {
  return (<u64>routeId * 0x94d049bb133111eb) ^ (<u64>(paramCount << 16) | 0xA5A5);
}

function handlerCatchall(routeId: u32, paramCount: i32): u64 {
  return (<u64>routeId * 0xd6e8feb86659fd93) ^ (<u64>(paramCount + 99));
}

export function resetRouter(): void {
  numNodes = 1;
  numEdges = 0;
  labelPoolLen = 0;
  totalSplits = 0;
  outParamCount = 0;
  outHandlerId = -1;

  nodeKind[0] = KIND_STATIC;
  nodeLabelOff[0] = 0;
  nodeLabelLen[0] = 0;
  nodeChildStart[0] = -1;
  nodeChildCount[0] = 0;
  nodeHasParam[0] = -1;
  nodeHasCatchall[0] = -1;
  for (let m: i32 = 0; m < (NUM_METHODS as i32); m++) {
    nodeHandler[m] = -1;
  }

  handlerTable[0] = handlerStatic;
  handlerTable[1] = handlerResource;
  handlerTable[2] = handlerNested;
  handlerTable[3] = handlerCatchall;
}

export function invokeHandler(routeId: u32, paramCount: i32): u64 {
  const fn = handlerTable[(routeId & 3) as i32];
  return fn(routeId, paramCount);
}

function allocNode(kind: u8, lblOff: i32, lblLen: i32): i32 {
  const id = numNodes++;
  nodeKind[id] = kind;
  nodeLabelOff[id] = lblOff;
  nodeLabelLen[id] = lblLen;
  nodeChildStart[id] = -1;
  nodeChildCount[id] = 0;
  nodeHasParam[id] = -1;
  nodeHasCatchall[id] = -1;
  const base = id * (NUM_METHODS as i32);
  for (let m: i32 = 0; m < (NUM_METHODS as i32); m++) {
    nodeHandler[base + m] = -1;
  }
  return id;
}

function pushLabelSlice(src: StaticArray<u8>, off: i32, len: i32): i32 {
  const dstOff = labelPoolLen;
  if (len > 0) {
    memory.copy(
      changetype<usize>(labelPool) + <usize>dstOff,
      changetype<usize>(src) + <usize>off,
      <usize>len
    );
    labelPoolLen += len;
  }
  return dstOff;
}

function pushLabelFromPool(off: i32, len: i32): i32 {
  const dstOff = labelPoolLen;
  if (len > 0) {
    memory.copy(
      changetype<usize>(labelPool) + <usize>dstOff,
      changetype<usize>(labelPool) + <usize>off,
      <usize>len
    );
    labelPoolLen += len;
  }
  return dstOff;
}

function loadStringToScratch(s: string): i32 {
  const n = s.length;
  for (let i: i32 = 0; i < n; i++) {
    unchecked((pathBuf[i] = <u8>s.charCodeAt(i)));
  }
  return n;
}

// Insert static child in sorted first-byte order
function addStaticChild(parent: i32, child: i32): void {
  const fb = labelPool[nodeLabelOff[child]];
  const eId = numEdges++;
  edgeTarget[eId] = child;
  edgeFirstByte[eId] = fb;

  let prev = -1;
  let cur = nodeChildStart[parent];
  while (cur != -1 && edgeFirstByte[cur] < fb) {
    prev = cur;
    cur = edgeNext[cur];
  }
  edgeNext[eId] = cur;
  if (prev == -1) {
    nodeChildStart[parent] = eId;
  } else {
    edgeNext[prev] = eId;
  }
  nodeChildCount[parent]++;
}

function findStaticEdge(parent: i32, firstByte: u8): i32 {
  let cur = nodeChildStart[parent];
  while (cur != -1) {
    const b = edgeFirstByte[cur];
    if (b == firstByte) return cur;
    if (b > firstByte) break;
    cur = edgeNext[cur];
  }
  return -1;
}

function splitNode(edgeIdx: i32, splitAt: i32): i32 {
  totalSplits++;
  const child = edgeTarget[edgeIdx];
  const oldOff = nodeLabelOff[child];
  const oldLen = nodeLabelLen[child];

  // New suffix node steals child's children, param/catchall links, and handlers
  const suffix = allocNode(KIND_STATIC, oldOff + splitAt, oldLen - splitAt);
  nodeChildStart[suffix] = nodeChildStart[child];
  nodeChildCount[suffix] = nodeChildCount[child];
  nodeHasParam[suffix] = nodeHasParam[child];
  nodeHasCatchall[suffix] = nodeHasCatchall[child];
  const cBase = child * (NUM_METHODS as i32);
  const sBase = suffix * (NUM_METHODS as i32);
  for (let m: i32 = 0; m < (NUM_METHODS as i32); m++) {
    nodeHandler[sBase + m] = nodeHandler[cBase + m];
    nodeHandler[cBase + m] = -1;
  }

  // Truncate original child into prefix node
  nodeLabelLen[child] = splitAt;
  nodeChildStart[child] = -1;
  nodeChildCount[child] = 0;
  nodeHasParam[child] = -1;
  nodeHasCatchall[child] = -1;
  addStaticChild(child, suffix);
  return child;
}

export function addRoute(method: u32, pattern: string, handlerId: i32): void {
  const plen = loadStringToScratch(pattern);
  let cur = 0;
  let i = 0;

  while (i < plen) {
    const ch = unchecked(pathBuf[i]);
    if (ch == 0x3a /* ':' */) {
      i++;
      const kStart = i;
      while (i < plen && unchecked(pathBuf[i]) != 0x2f /* '/' */) {
        i++;
      }
      const kLen = i - kStart;
      let pNode = nodeHasParam[cur];
      if (pNode == -1) {
        const lbl = pushLabelSlice(pathBuf, kStart, kLen);
        pNode = allocNode(KIND_PARAM, lbl, kLen);
        nodeHasParam[cur] = pNode;
      }
      cur = pNode;
      continue;
    }

    if (ch == 0x2a /* '*' */) {
      i++;
      const kStart = i;
      const kLen = plen - kStart;
      let cNode = nodeHasCatchall[cur];
      if (cNode == -1) {
        const lbl = pushLabelSlice(pathBuf, kStart, kLen);
        cNode = allocNode(KIND_CATCHALL, lbl, kLen);
        nodeHasCatchall[cur] = cNode;
      }
      cur = cNode;
      i = plen;
      break;
    }

    // Static segment until next ':' or '*'
    const segStart = i;
    while (i < plen) {
      const c = unchecked(pathBuf[i]);
      if (c == 0x3a || c == 0x2a) break;
      i++;
    }
    let segOff = segStart;
    let segLen = i - segStart;

    while (segLen > 0) {
      const edgeIdx = findStaticEdge(cur, unchecked(pathBuf[segOff]));
      if (edgeIdx == -1) {
        const lbl = pushLabelSlice(pathBuf, segOff, segLen);
        const child = allocNode(KIND_STATIC, lbl, segLen);
        addStaticChild(cur, child);
        cur = child;
        break;
      }

      let child = edgeTarget[edgeIdx];
      const cOff = nodeLabelOff[child];
      const cLen = nodeLabelLen[child];
      const maxCommon = segLen < cLen ? segLen : cLen;
      let lcp = 0;
      while (lcp < maxCommon && unchecked(pathBuf[segOff + lcp]) == unchecked(labelPool[cOff + lcp])) {
        lcp++;
      }

      if (lcp < cLen) {
        child = splitNode(edgeIdx, lcp);
      }
      cur = child;
      segOff += lcp;
      segLen -= lcp;
    }
  }

  nodeHandler[cur * (NUM_METHODS as i32) + (method as i32)] = handlerId;
}

@inline
function matchStaticPrefix(pathOff: i32, lblOff: i32, len: i32): bool {
  let i = 0;
  // SIMD128 16-byte prefix comparison for long static segments
  while (i + 16 <= len) {
    const vp = v128.load(changetype<usize>(pathBuf) + <usize>(pathOff + i));
    const vl = v128.load(changetype<usize>(labelPool) + <usize>(lblOff + i));
    const eq = i8x16.eq(vp, vl);
    if (i8x16.bitmask(eq) != 0xffff) return false;
    i += 16;
  }
  while (i < len) {
    if (unchecked(pathBuf[pathOff + i]) != unchecked(labelPool[lblOff + i])) return false;
    i++;
  }
  return true;
}

function matchRecursive(node: i32, method: u32, pos: i32, plen: i32, paramIdx: i32): i32 {
  if (pos == plen) {
    const h = nodeHandler[node * (NUM_METHODS as i32) + (method as i32)];
    if (h != -1) {
      outParamCount = paramIdx;
      return h;
    }
    // Check empty catchall at trailing slash or end
    const ca = nodeHasCatchall[node];
    if (ca != -1) {
      const ch = nodeHandler[ca * (NUM_METHODS as i32) + (method as i32)];
      if (ch != -1 && paramIdx < MAX_PARAMS) {
        unchecked((outParamKeyOff[paramIdx] = nodeLabelOff[ca]));
        unchecked((outParamKeyLen[paramIdx] = nodeLabelLen[ca]));
        unchecked((outParamValOff[paramIdx] = pos));
        unchecked((outParamValLen[paramIdx] = 0));
        outParamCount = paramIdx + 1;
        return ch;
      }
    }
    return -1;
  }

  // 1. Static priority
  const edgeIdx = findStaticEdge(node, unchecked(pathBuf[pos]));
  if (edgeIdx != -1) {
    const child = edgeTarget[edgeIdx];
    const cLen = nodeLabelLen[child];
    if (pos + cLen <= plen && matchStaticPrefix(pos, nodeLabelOff[child], cLen)) {
      const res = matchRecursive(child, method, pos + cLen, plen, paramIdx);
      if (res != -1) return res;
    }
  }

  // 2. :param priority (matches up to next '/' or end)
  const pNode = nodeHasParam[node];
  if (pNode != -1 && paramIdx < MAX_PARAMS) {
    let end = pos;
    while (end < plen && unchecked(pathBuf[end]) != 0x2f /* '/' */) {
      end++;
    }
    if (end > pos) {
      const res = matchRecursive(pNode, method, end, plen, paramIdx + 1);
      if (res != -1) {
        unchecked((outParamKeyOff[paramIdx] = nodeLabelOff[pNode]));
        unchecked((outParamKeyLen[paramIdx] = nodeLabelLen[pNode]));
        unchecked((outParamValOff[paramIdx] = pos));
        unchecked((outParamValLen[paramIdx] = end - pos));
        return res;
      }
    }
  }

  // 3. *catchall priority (matches remainder of path)
  const cNode = nodeHasCatchall[node];
  if (cNode != -1 && paramIdx < MAX_PARAMS) {
    const ch = nodeHandler[cNode * (NUM_METHODS as i32) + (method as i32)];
    if (ch != -1) {
      unchecked((outParamKeyOff[paramIdx] = nodeLabelOff[cNode]));
      unchecked((outParamKeyLen[paramIdx] = nodeLabelLen[cNode]));
      unchecked((outParamValOff[paramIdx] = pos));
      unchecked((outParamValLen[paramIdx] = plen - pos));
      outParamCount = paramIdx + 1;
      return ch;
    }
  }

  return -1;
}

export function matchRoute(method: u32, path: string): i32 {
  const plen = loadStringToScratch(path);
  outParamCount = 0;
  outHandlerId = matchRecursive(0, method, 0, plen, 0);
  return outHandlerId;
}

export function hashMatchedParams(h: u64): u64 {
  for (let i: i32 = 0; i < outParamCount; i++) {
    const kOff = unchecked(outParamKeyOff[i]);
    const kLen = unchecked(outParamKeyLen[i]);
    for (let j: i32 = 0; j < kLen; j++) {
      h ^= <u64>unchecked(labelPool[kOff + j]);
      h *= 0x100000001b3;
    }
    const vOff = unchecked(outParamValOff[i]);
    const vLen = unchecked(outParamValLen[i]);
    for (let j: i32 = 0; j < vLen; j++) {
      h ^= <u64>unchecked(pathBuf[vOff + j]);
      h *= 0x100000001b3;
    }
  }
  return h;
}

export function getParamValEquals(idx: i32, expected: string): bool {
  if (idx < 0 || idx >= outParamCount) return false;
  const vOff = unchecked(outParamValOff[idx]);
  const vLen = unchecked(outParamValLen[idx]);
  if (vLen != expected.length) return false;
  for (let i: i32 = 0; i < vLen; i++) {
    if (unchecked(pathBuf[vOff + i]) != <u8>expected.charCodeAt(i)) return false;
  }
  return true;
}

export function getNumNodes(): i32 {
  return numNodes;
}
