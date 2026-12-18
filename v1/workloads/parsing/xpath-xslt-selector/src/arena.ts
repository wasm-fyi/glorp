// Static linear-memory arenas for XML DOM, Attributes, Namespaces, Strings,
// XPath AST, NodeSets, and XSLT output. Resettable on every benchmark() call
// for zero heap growth and exact determinism.

// ---- Arena Capacities ----
export const MAX_XML_BYTES: i32 = 98304;       // 96 KiB raw XML input
export const MAX_TEXT_POOL: i32 = 131072;      // 128 KiB decoded text/names/strings
export const MAX_NODES: i32 = 8192;            // XML DOM nodes
export const MAX_ATTRS: i32 = 12288;           // XML attributes
export const MAX_NS_BINDINGS: i32 = 1024;      // Namespace scope stack entries
export const MAX_XPATH_NODES: i32 = 512;       // XPath AST nodes
export const MAX_XPATH_STEPS: i32 = 256;       // XPath location steps
export const MAX_NODESET_POOL: i32 = 32768;    // Pooled i32 node handles for NodeSets
export const MAX_OUT_BYTES: i32 = 65536;       // 64 KiB XSLT output buffer
export const MAX_QUERY_BYTES: i32 = 2048;      // Query scratch buffer

// ---- Static Memory Backing ----
export const XML_BUF: usize = memory.data(MAX_XML_BYTES);
export const TEXT_POOL: usize = memory.data(MAX_TEXT_POOL);
export const OUT_BUF: usize = memory.data(MAX_OUT_BYTES);
export const QUERY_BUF: usize = memory.data(MAX_QUERY_BYTES);

// Node layout: 12 x i32 = 48 bytes per node
// +0:  kind (0=DOCUMENT, 1=ELEMENT, 2=TEXT, 3=COMMENT, 4=PI, 5=CDATA, 6=ATTR_WRAPPER)
// +4:  parent
// +8:  firstChild
// +12: lastChild
// +16: nextSibling
// +20: prevSibling
// +24: nameOff (prefix:local or local for elem/pi; text offset for text/comment)
// +28: nameLen (byte length of full qname or text)
// +32: localOff (local-name offset in TEXT_POOL)
// +36: localLen
// +40: nsUriOff (resolved namespace URI offset in TEXT_POOL, -1 if none)
// +44: nsUriLen (and for ELEMENT: packed attr info in separate arrays)
export const NODE_STRIDE: i32 = 48;
export const NODE_MEM: usize = memory.data(MAX_NODES * NODE_STRIDE);
export const NODE_FIRST_ATTR: usize = memory.data(MAX_NODES * 4);
export const NODE_ATTR_COUNT: usize = memory.data(MAX_NODES * 4);
export const NODE_PREFIX_OFF: usize = memory.data(MAX_NODES * 4);
export const NODE_PREFIX_LEN: usize = memory.data(MAX_NODES * 4);
export const NODE_DOC_ORDER: usize = memory.data(MAX_NODES * 4);
export const NODE_DEPTH: usize = memory.data(MAX_NODES * 4);

// Attribute layout: 10 x i32 = 40 bytes per attribute
// +0:  ownerElem
// +4:  nextAttr
// +8:  prefixOff
// +12: prefixLen
// +16: localOff
// +20: localLen
// +24: nsUriOff
// +28: nsUriLen
// +32: valOff
// +36: valLen
export const ATTR_STRIDE: i32 = 40;
export const ATTR_MEM: usize = memory.data(MAX_ATTRS * ATTR_STRIDE);

// Namespace binding stack: 6 x i32 = 24 bytes per entry
// +0: prefixOff, +4: prefixLen, +8: uriOff, +12: uriLen, +16: elemDepth, +20: uriHash
export const NS_STRIDE: i32 = 24;
export const NS_MEM: usize = memory.data(MAX_NS_BINDINGS * NS_STRIDE);

// Static namespace prefix map for XPath query resolution (up to 32 bindings)
export const XPATH_NS_MEM: usize = memory.data(32 * 16); // prefixOff, prefixLen, uriOff, uriLen
export let xpathNsCount: i32 = 0;

// XPath AST Node layout: 8 x i32 = 32 bytes per expr node
// +0: opKind
// +4: a (left child / axis / int arg / strOff)
// +8: b (right child / nodeTestKind / strLen)
// +12: c (extra: predHead / argCount / funcId / testPrefixOff)
// +16: d (testPrefixLen)
// +20: e (testLocalOff)
// +24: f (testLocalLen)
// +28: nextInList (for step chain, predicate chain, or func arg chain)
export const AST_STRIDE: i32 = 32;
export const AST_MEM: usize = memory.data(MAX_XPATH_NODES * AST_STRIDE);
export const AST_NUMS: usize = memory.data(MAX_XPATH_NODES * 8); // f64 payload for number literals

// NodeSet pool (stores tagged handles: >= 0 is DOM node id; < 0 encodes attribute id = -(attrId + 1))
export const NODESET_POOL: usize = memory.data(MAX_NODESET_POOL * 4);
// Scratch array for document-order deduplication/sorting (up to MAX_NODES + MAX_ATTRS)
export const SEEN_STAMP: usize = memory.data((MAX_NODES + MAX_ATTRS) * 4);

// ---- Node Kind Constants ----
export const NK_DOCUMENT: i32 = 0;
export const NK_ELEMENT: i32 = 1;
export const NK_TEXT: i32 = 2;
export const NK_COMMENT: i32 = 3;
export const NK_PI: i32 = 4;
export const NK_CDATA: i32 = 5;

// ---- Mutable Arena Cursors ----
export let xmlLen: i32 = 0;
export let textPtr: i32 = 0;
export let nodeCount: i32 = 0;
export let attrCount: i32 = 0;
export let nsTop: i32 = 0;
export let astCount: i32 = 0;
export let nsPoolPtr: i32 = 0;
export let outLen: i32 = 0;
export let seenEpoch: i32 = 1;

export function resetAllArenas(): void {
  xmlLen = 0;
  textPtr = 0;
  nodeCount = 0;
  attrCount = 0;
  nsTop = 0;
  xpathNsCount = 0;
  astCount = 0;
  nsPoolPtr = 0;
  outLen = 0;
  seenEpoch += 1;
  if (seenEpoch > 0x3fffffff) {
    for (let i: i32 = 0; i < MAX_NODES + MAX_ATTRS; i++) {
      store<i32>(SEEN_STAMP + (<usize>i << 2), 0);
    }
    seenEpoch = 1;
  }
}

export function resetDomArena(): void {
  textPtr = 0;
  nodeCount = 0;
  attrCount = 0;
  nsTop = 0;
  xpathNsCount = 0;
  astCount = 0;
  nsPoolPtr = 0;
  outLen = 0;
}

export function resetXPathArena(): void {
  astCount = 0;
  nsPoolPtr = 0;
}

export function setXmlLen(n: i32): void {
  xmlLen = n;
}

export function setTextPtr(p: i32): void {
  textPtr = p;
}

export function setNsPoolPtr(p: i32): void {
  nsPoolPtr = p;
}

export function nextSeenEpoch(): i32 {
  seenEpoch += 1;
  if (seenEpoch > 0x3fffffff) {
    for (let i: i32 = 0; i < MAX_NODES + MAX_ATTRS; i++) {
      store<i32>(SEEN_STAMP + (<usize>i << 2), 0);
    }
    seenEpoch = 1;
  }
  return seenEpoch;
}

// ---- Text Pool Helpers ----
export function poolPushByte(b: u8): void {
  assert(textPtr < MAX_TEXT_POOL);
  store<u8>(TEXT_POOL + <usize>textPtr, b);
  textPtr += 1;
}

export function poolAppendAsciiLit(s: string): i32 {
  const start = textPtr;
  const n = s.length;
  assert(textPtr + n <= MAX_TEXT_POOL);
  const srcPtr = changetype<usize>(s);
  for (let i: i32 = 0; i < n; i++) {
    const ch = load<u16>(srcPtr + (<usize>i << 1));
    store<u8>(TEXT_POOL + <usize>(textPtr + i), <u8>(ch & 0xff));
  }
  textPtr += n;
  return start;
}

export function poolAppendSlice(srcBase: usize, off: i32, len: i32): i32 {
  const start = textPtr;
  assert(textPtr + len <= MAX_TEXT_POOL);
  for (let i: i32 = 0; i < len; i++) {
    store<u8>(TEXT_POOL + <usize>(textPtr + i), load<u8>(srcBase + <usize>(off + i)));
  }
  textPtr += len;
  return start;
}

export function outPushByte(b: u8): void {
  if (outLen < MAX_OUT_BYTES) {
    store<u8>(OUT_BUF + <usize>outLen, b);
    outLen += 1;
  }
}

export function outAppendLit(s: string): void {
  const n = s.length;
  const srcPtr = changetype<usize>(s);
  for (let i: i32 = 0; i < n; i++) {
    if (outLen < MAX_OUT_BYTES) {
      store<u8>(OUT_BUF + <usize>outLen, <u8>(load<u16>(srcPtr + (<usize>i << 1)) & 0xff));
      outLen += 1;
    }
  }
}

export function outAppendPool(off: i32, len: i32): void {
  if (off < 0 || len <= 0) return;
  for (let i: i32 = 0; i < len; i++) {
    if (outLen < MAX_OUT_BYTES) {
      store<u8>(OUT_BUF + <usize>outLen, load<u8>(TEXT_POOL + <usize>(off + i)));
      outLen += 1;
    }
  }
}

export function outAppendI32(v: i32): void {
  if (v < 0) {
    outPushByte(45);
    v = -v;
  }
  if (v == 0) {
    outPushByte(48);
    return;
  }
  let tmp: i32 = v;
  let digits: i32 = 0;
  let rev: i64 = 0;
  while (tmp > 0) {
    rev = rev * 10 + <i64>(tmp % 10);
    tmp = tmp / 10;
    digits += 1;
  }
  for (let i: i32 = 0; i < digits; i++) {
    outPushByte(<u8>(48 + <i32>(rev % 10)));
    rev = rev / 10;
  }
}

export function writeQueryLit(s: string): i32 {
  const n = s.length;
  assert(n <= MAX_QUERY_BYTES);
  const srcPtr = changetype<usize>(s);
  for (let i: i32 = 0; i < n; i++) {
    store<u8>(QUERY_BUF + <usize>i, <u8>(load<u16>(srcPtr + (<usize>i << 1)) & 0xff));
  }
  return n;
}

// ---- Byte-slice comparison & hashing ----
export function sliceEq(aBase: usize, aOff: i32, aLen: i32, bBase: usize, bOff: i32, bLen: i32): bool {
  if (aLen != bLen) return false;
  for (let i: i32 = 0; i < aLen; i++) {
    if (load<u8>(aBase + <usize>(aOff + i)) != load<u8>(bBase + <usize>(bOff + i))) {
      return false;
    }
  }
  return true;
}

export function sliceEqLit(base: usize, off: i32, len: i32, lit: string): bool {
  if (len != lit.length) return false;
  const p = changetype<usize>(lit);
  for (let i: i32 = 0; i < len; i++) {
    if (load<u8>(base + <usize>(off + i)) != <u8>(load<u16>(p + (<usize>i << 1)) & 0xff)) {
      return false;
    }
  }
  return true;
}

export function fnv64Bytes(base: usize, off: i32, len: i32): u64 {
  let h: u64 = 0xcbf29ce484222325;
  for (let i: i32 = 0; i < len; i++) {
    h ^= <u64>load<u8>(base + <usize>(off + i));
    h *= 0x100000001b3;
  }
  return h;
}

export function fnv32Bytes(base: usize, off: i32, len: i32): u32 {
  let h: u32 = 0x811c9dc5;
  for (let i: i32 = 0; i < len; i++) {
    h ^= <u32>load<u8>(base + <usize>(off + i));
    h *= 0x01000193;
  }
  return h;
}

export function mix64(acc: u64, v: u64): u64 {
  let x: u64 = (acc ^ v) + 0x9e3779b97f4a7c15;
  x = (x ^ (x >> 30)) * 0xbf58476d1ce4e5b9;
  x = (x ^ (x >> 27)) * 0x94d049bb133111eb;
  return x ^ (x >> 31);
}

// ---- DOM Node Accessors ----
export function allocNode(kind: i32, parent: i32, depth: i32): i32 {
  assert(nodeCount < MAX_NODES);
  const id = nodeCount;
  nodeCount += 1;
  const p = NODE_MEM + <usize>(id * NODE_STRIDE);
  store<i32>(p + 0, kind);
  store<i32>(p + 4, parent);
  store<i32>(p + 8, -1);  // firstChild
  store<i32>(p + 12, -1); // lastChild
  store<i32>(p + 16, -1); // nextSibling
  store<i32>(p + 20, -1); // prevSibling
  store<i32>(p + 24, -1); // nameOff
  store<i32>(p + 28, 0);  // nameLen
  store<i32>(p + 32, -1); // localOff
  store<i32>(p + 36, 0);  // localLen
  store<i32>(p + 40, -1); // nsUriOff
  store<i32>(p + 44, 0);  // nsUriLen
  store<i32>(NODE_FIRST_ATTR + (<usize>id << 2), -1);
  store<i32>(NODE_ATTR_COUNT + (<usize>id << 2), 0);
  store<i32>(NODE_PREFIX_OFF + (<usize>id << 2), -1);
  store<i32>(NODE_PREFIX_LEN + (<usize>id << 2), 0);
  store<i32>(NODE_DOC_ORDER + (<usize>id << 2), id);
  store<i32>(NODE_DEPTH + (<usize>id << 2), depth);

  if (parent >= 0) {
    const pp = NODE_MEM + <usize>(parent * NODE_STRIDE);
    const prevLast = load<i32>(pp + 12);
    if (prevLast < 0) {
      store<i32>(pp + 8, id);
      store<i32>(pp + 12, id);
    } else {
      store<i32>(NODE_MEM + <usize>(prevLast * NODE_STRIDE) + 16, id);
      store<i32>(p + 20, prevLast);
      store<i32>(pp + 12, id);
    }
  }
  return id;
}

@inline export function nodeKind(id: i32): i32 { return load<i32>(NODE_MEM + <usize>(id * NODE_STRIDE) + 0); }
@inline export function nodeParent(id: i32): i32 { return load<i32>(NODE_MEM + <usize>(id * NODE_STRIDE) + 4); }
@inline export function nodeFirstChild(id: i32): i32 { return load<i32>(NODE_MEM + <usize>(id * NODE_STRIDE) + 8); }
@inline export function nodeLastChild(id: i32): i32 { return load<i32>(NODE_MEM + <usize>(id * NODE_STRIDE) + 12); }
@inline export function nodeNextSib(id: i32): i32 { return load<i32>(NODE_MEM + <usize>(id * NODE_STRIDE) + 16); }
@inline export function nodePrevSib(id: i32): i32 { return load<i32>(NODE_MEM + <usize>(id * NODE_STRIDE) + 20); }
@inline export function nodeNameOff(id: i32): i32 { return load<i32>(NODE_MEM + <usize>(id * NODE_STRIDE) + 24); }
@inline export function nodeNameLen(id: i32): i32 { return load<i32>(NODE_MEM + <usize>(id * NODE_STRIDE) + 28); }
@inline export function nodeLocalOff(id: i32): i32 { return load<i32>(NODE_MEM + <usize>(id * NODE_STRIDE) + 32); }
@inline export function nodeLocalLen(id: i32): i32 { return load<i32>(NODE_MEM + <usize>(id * NODE_STRIDE) + 36); }
@inline export function nodeNsOff(id: i32): i32 { return load<i32>(NODE_MEM + <usize>(id * NODE_STRIDE) + 40); }
@inline export function nodeNsLen(id: i32): i32 { return load<i32>(NODE_MEM + <usize>(id * NODE_STRIDE) + 44); }
@inline export function nodeFirstAttr(id: i32): i32 { return load<i32>(NODE_FIRST_ATTR + (<usize>id << 2)); }
@inline export function nodeAttrCount(id: i32): i32 { return load<i32>(NODE_ATTR_COUNT + (<usize>id << 2)); }
@inline export function nodePrefixOff(id: i32): i32 { return load<i32>(NODE_PREFIX_OFF + (<usize>id << 2)); }
@inline export function nodePrefixLen(id: i32): i32 { return load<i32>(NODE_PREFIX_LEN + (<usize>id << 2)); }
@inline export function nodeDocOrder(id: i32): i32 { return load<i32>(NODE_DOC_ORDER + (<usize>id << 2)); }
@inline export function nodeDepth(id: i32): i32 { return load<i32>(NODE_DEPTH + (<usize>id << 2)); }

export function setNodeName(id: i32, qOff: i32, qLen: i32, preOff: i32, preLen: i32, locOff: i32, locLen: i32): void {
  const p = NODE_MEM + <usize>(id * NODE_STRIDE);
  store<i32>(p + 24, qOff);
  store<i32>(p + 28, qLen);
  store<i32>(p + 32, locOff);
  store<i32>(p + 36, locLen);
  store<i32>(NODE_PREFIX_OFF + (<usize>id << 2), preOff);
  store<i32>(NODE_PREFIX_LEN + (<usize>id << 2), preLen);
}

export function setNodeNs(id: i32, uriOff: i32, uriLen: i32): void {
  const p = NODE_MEM + <usize>(id * NODE_STRIDE);
  store<i32>(p + 40, uriOff);
  store<i32>(p + 44, uriLen);
}

// ---- Attribute Accessors ----
export function allocAttr(
  ownerElem: i32,
  preOff: i32,
  preLen: i32,
  locOff: i32,
  locLen: i32,
  uriOff: i32,
  uriLen: i32,
  valOff: i32,
  valLen: i32
): i32 {
  assert(attrCount < MAX_ATTRS);
  const id = attrCount;
  attrCount += 1;
  const p = ATTR_MEM + <usize>(id * ATTR_STRIDE);
  store<i32>(p + 0, ownerElem);
  store<i32>(p + 4, -1);
  store<i32>(p + 8, preOff);
  store<i32>(p + 12, preLen);
  store<i32>(p + 16, locOff);
  store<i32>(p + 20, locLen);
  store<i32>(p + 24, uriOff);
  store<i32>(p + 28, uriLen);
  store<i32>(p + 32, valOff);
  store<i32>(p + 36, valLen);

  // Append to owner element's attribute linked list
  const first = nodeFirstAttr(ownerElem);
  if (first < 0) {
    store<i32>(NODE_FIRST_ATTR + (<usize>ownerElem << 2), id);
  } else {
    let cur = first;
    while (true) {
      const nxt = load<i32>(ATTR_MEM + <usize>(cur * ATTR_STRIDE) + 4);
      if (nxt < 0) {
        store<i32>(ATTR_MEM + <usize>(cur * ATTR_STRIDE) + 4, id);
        break;
      }
      cur = nxt;
    }
  }
  store<i32>(NODE_ATTR_COUNT + (<usize>ownerElem << 2), nodeAttrCount(ownerElem) + 1);
  return id;
}

@inline export function attrOwner(id: i32): i32 { return load<i32>(ATTR_MEM + <usize>(id * ATTR_STRIDE) + 0); }
@inline export function attrNext(id: i32): i32 { return load<i32>(ATTR_MEM + <usize>(id * ATTR_STRIDE) + 4); }
@inline export function attrPrefixOff(id: i32): i32 { return load<i32>(ATTR_MEM + <usize>(id * ATTR_STRIDE) + 8); }
@inline export function attrPrefixLen(id: i32): i32 { return load<i32>(ATTR_MEM + <usize>(id * ATTR_STRIDE) + 12); }
@inline export function attrLocalOff(id: i32): i32 { return load<i32>(ATTR_MEM + <usize>(id * ATTR_STRIDE) + 16); }
@inline export function attrLocalLen(id: i32): i32 { return load<i32>(ATTR_MEM + <usize>(id * ATTR_STRIDE) + 20); }
@inline export function attrNsOff(id: i32): i32 { return load<i32>(ATTR_MEM + <usize>(id * ATTR_STRIDE) + 24); }
@inline export function attrNsLen(id: i32): i32 { return load<i32>(ATTR_MEM + <usize>(id * ATTR_STRIDE) + 28); }
@inline export function attrValOff(id: i32): i32 { return load<i32>(ATTR_MEM + <usize>(id * ATTR_STRIDE) + 32); }
@inline export function attrValLen(id: i32): i32 { return load<i32>(ATTR_MEM + <usize>(id * ATTR_STRIDE) + 36); }

// ---- Namespace Binding Stack ----
export function pushNsBinding(preOff: i32, preLen: i32, uriOff: i32, uriLen: i32, depth: i32): void {
  assert(nsTop < MAX_NS_BINDINGS);
  const p = NS_MEM + <usize>(nsTop * NS_STRIDE);
  store<i32>(p + 0, preOff);
  store<i32>(p + 4, preLen);
  store<i32>(p + 8, uriOff);
  store<i32>(p + 12, uriLen);
  store<i32>(p + 16, depth);
  store<i32>(p + 20, <i32>fnv32Bytes(TEXT_POOL, uriOff, uriLen));
  nsTop += 1;

  // Also register prefix->URI into XPath query namespace map if new
  if (preLen > 0 && xpathNsCount < 32) {
    let exists = false;
    for (let i: i32 = 0; i < xpathNsCount; i++) {
      const xp = XPATH_NS_MEM + <usize>(i * 16);
      if (sliceEq(TEXT_POOL, load<i32>(xp), load<i32>(xp + 4), TEXT_POOL, preOff, preLen)) {
        exists = true;
        break;
      }
    }
    if (!exists) {
      const xp = XPATH_NS_MEM + <usize>(xpathNsCount * 16);
      store<i32>(xp + 0, preOff);
      store<i32>(xp + 4, preLen);
      store<i32>(xp + 8, uriOff);
      store<i32>(xp + 12, uriLen);
      xpathNsCount += 1;
    }
  }
}

export function popNsBindingsAtDepth(depth: i32): void {
  while (nsTop > 0) {
    const p = NS_MEM + <usize>((nsTop - 1) * NS_STRIDE);
    if (load<i32>(p + 16) < depth) break;
    nsTop -= 1;
  }
}

// Resolve namespace prefix from current scope stack. Returns index in NS_MEM or -1.
export function lookupNsPrefix(preBase: usize, preOff: i32, preLen: i32): i32 {
  for (let i: i32 = nsTop - 1; i >= 0; i--) {
    const p = NS_MEM + <usize>(i * NS_STRIDE);
    const bOff = load<i32>(p + 0);
    const bLen = load<i32>(p + 4);
    if (preLen == 0) {
      if (bLen == 0) return i;
    } else if (bLen == preLen && sliceEq(TEXT_POOL, bOff, bLen, preBase, preOff, preLen)) {
      return i;
    }
  }
  return -1;
}

export function lookupXPathNsPrefix(preBase: usize, preOff: i32, preLen: i32): i32 {
  for (let i: i32 = 0; i < xpathNsCount; i++) {
    const xp = XPATH_NS_MEM + <usize>(i * 16);
    if (sliceEq(TEXT_POOL, load<i32>(xp), load<i32>(xp + 4), preBase, preOff, preLen)) {
      return i;
    }
  }
  return -1;
}

// ---- XPath AST Allocator ----
export function allocAst(opKind: i32, a: i32, b: i32, c: i32): i32 {
  assert(astCount < MAX_XPATH_NODES);
  const id = astCount;
  astCount += 1;
  const p = AST_MEM + <usize>(id * AST_STRIDE);
  store<i32>(p + 0, opKind);
  store<i32>(p + 4, a);
  store<i32>(p + 8, b);
  store<i32>(p + 12, c);
  store<i32>(p + 16, 0);
  store<i32>(p + 20, -1);
  store<i32>(p + 24, 0);
  store<i32>(p + 28, -1);
  store<f64>(AST_NUMS + (<usize>id << 3), 0.0);
  return id;
}

@inline export function astKind(id: i32): i32 { return load<i32>(AST_MEM + <usize>(id * AST_STRIDE) + 0); }
@inline export function astA(id: i32): i32 { return load<i32>(AST_MEM + <usize>(id * AST_STRIDE) + 4); }
@inline export function astB(id: i32): i32 { return load<i32>(AST_MEM + <usize>(id * AST_STRIDE) + 8); }
@inline export function astC(id: i32): i32 { return load<i32>(AST_MEM + <usize>(id * AST_STRIDE) + 12); }
@inline export function astD(id: i32): i32 { return load<i32>(AST_MEM + <usize>(id * AST_STRIDE) + 16); }
@inline export function astE(id: i32): i32 { return load<i32>(AST_MEM + <usize>(id * AST_STRIDE) + 20); }
@inline export function astF(id: i32): i32 { return load<i32>(AST_MEM + <usize>(id * AST_STRIDE) + 24); }
@inline export function astNext(id: i32): i32 { return load<i32>(AST_MEM + <usize>(id * AST_STRIDE) + 28); }
@inline export function astNum(id: i32): f64 { return load<f64>(AST_NUMS + (<usize>id << 3)); }

export function setAstExtra(id: i32, d: i32, e: i32, f: i32): void {
  const p = AST_MEM + <usize>(id * AST_STRIDE);
  store<i32>(p + 16, d);
  store<i32>(p + 20, e);
  store<i32>(p + 24, f);
}

export function setAstNext(id: i32, nxt: i32): void {
  store<i32>(AST_MEM + <usize>(id * AST_STRIDE) + 28, nxt);
}

export function setAstC(id: i32, c: i32): void {
  store<i32>(AST_MEM + <usize>(id * AST_STRIDE) + 12, c);
}

export function setAstNum(id: i32, v: f64): void {
  store<f64>(AST_NUMS + (<usize>id << 3), v);
}

// ---- NodeSet Pool Helpers ----
export function nsPoolAlloc(count: i32): i32 {
  assert(nsPoolPtr + count <= MAX_NODESET_POOL);
  const start = nsPoolPtr;
  nsPoolPtr += count;
  return start;
}

export function nsPoolPush(handle: i32): void {
  assert(nsPoolPtr < MAX_NODESET_POOL);
  store<i32>(NODESET_POOL + (<usize>nsPoolPtr << 2), handle);
  nsPoolPtr += 1;
}
