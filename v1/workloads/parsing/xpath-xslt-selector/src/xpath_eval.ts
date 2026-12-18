// Full XPath 1.0 AST Evaluator over the static DOM arena.
// Zero heap allocations: uses a static value stack and pooled NodeSets.
import {
  TEXT_POOL,
  NODESET_POOL,
  SEEN_STAMP,
  XPATH_NS_MEM,
  NK_DOCUMENT,
  NK_ELEMENT,
  NK_TEXT,
  NK_COMMENT,
  NK_PI,
  NK_CDATA,
  MAX_NODES,
  nodeCount,
  nsPoolPtr,
  textPtr,
  setNsPoolPtr,
  setTextPtr,
  nsPoolPush,
  nextSeenEpoch,
  poolPushByte,
  poolAppendSlice,
  nodeKind,
  nodeParent,
  nodeFirstChild,
  nodeNextSib,
  nodePrevSib,
  nodeNameOff,
  nodeNameLen,
  nodeLocalOff,
  nodeLocalLen,
  nodeNsOff,
  nodeNsLen,
  nodeFirstAttr,
  nodeDocOrder,
  attrOwner,
  attrNext,
  attrPrefixOff,
  attrPrefixLen,
  attrLocalOff,
  attrLocalLen,
  attrNsOff,
  attrNsLen,
  attrValOff,
  attrValLen,
  lookupXPathNsPrefix,
  astKind,
  astA,
  astB,
  astC,
  astD,
  astE,
  astNext,
  astNum,
  sliceEq,
} from "./arena";

import {
  AX_CHILD,
  AX_DESCENDANT,
  AX_DESCENDANT_OR_SELF,
  AX_PARENT,
  AX_ANCESTOR,
  AX_ANCESTOR_OR_SELF,
  AX_FOLLOWING_SIBLING,
  AX_PRECEDING_SIBLING,
  AX_FOLLOWING,
  AX_PRECEDING,
  AX_ATTRIBUTE,
  AX_SELF,
  AX_NAMESPACE,
  NT_ANY,
  NT_NAME,
  NT_NS_ANY,
  NT_NODE,
  NT_TEXT,
  NT_COMMENT,
  NT_PI,
  EX_PATH,
  EX_STEP,
  EX_OR,
  EX_AND,
  EX_EQ,
  EX_NEQ,
  EX_LT,
  EX_LE,
  EX_GT,
  EX_GE,
  EX_ADD,
  EX_SUB,
  EX_MUL,
  EX_DIV,
  EX_MOD,
  EX_NEG,
  EX_UNION,
  EX_FILTER,
  EX_LITERAL,
  EX_NUMBER,
  EX_FUNC,
  FN_POSITION,
  FN_LAST,
  FN_COUNT,
  FN_NAME,
  FN_LOCAL_NAME,
  FN_NAMESPACE_URI,
  FN_STRING,
  FN_CONCAT,
  FN_STARTS_WITH,
  FN_CONTAINS,
  FN_SUBSTRING,
  FN_STRING_LENGTH,
  FN_NORMALIZE_SPACE,
  FN_BOOLEAN,
  FN_NOT,
  FN_TRUE,
  FN_FALSE,
  FN_NUMBER,
  FN_SUM,
  FN_FLOOR,
  FN_CEILING,
  FN_ROUND,
  unpackOff,
  unpackLen,
} from "./xpath_ast";

// ---- XPath Value Types ----
export const VT_NODESET: i32 = 0; // a=poolStart, b=count
export const VT_NUMBER: i32 = 1;  // num=f64
export const VT_BOOLEAN: i32 = 2; // a=0 or 1
export const VT_STRING: i32 = 3;  // a=textPoolOff, b=len

// Static value stack (256 slots x 24 bytes: kind, a, b, pad, f64)
const VAL_STACK_MAX: i32 = 256;
const VAL_STRIDE: i32 = 24;
const VAL_STACK: usize = memory.data(VAL_STACK_MAX * VAL_STRIDE);
let valSp: i32 = 0;

export function resetValStack(): void {
  valSp = 0;
}

@inline function pushVal(kind: i32, a: i32, b: i32, num: f64): i32 {
  assert(valSp < VAL_STACK_MAX);
  const idx = valSp;
  valSp += 1;
  const p = VAL_STACK + <usize>(idx * VAL_STRIDE);
  store<i32>(p + 0, kind);
  store<i32>(p + 4, a);
  store<i32>(p + 8, b);
  store<f64>(p + 16, num);
  return idx;
}

@inline export function valKind(idx: i32): i32 { return load<i32>(VAL_STACK + <usize>(idx * VAL_STRIDE) + 0); }
@inline export function valA(idx: i32): i32 { return load<i32>(VAL_STACK + <usize>(idx * VAL_STRIDE) + 4); }
@inline export function valB(idx: i32): i32 { return load<i32>(VAL_STACK + <usize>(idx * VAL_STRIDE) + 8); }
@inline export function valNum(idx: i32): f64 { return load<f64>(VAL_STACK + <usize>(idx * VAL_STRIDE) + 16); }

// Handle encoding: >= 0 is DOM nodeId; < 0 is attribute -(attrId + 1)
@inline export function encodeAttr(attrId: i32): i32 { return -(attrId + 1); }
@inline export function isAttrHandle(h: i32): bool { return h < 0; }
@inline export function decodeAttr(h: i32): i32 { return -h - 1; }

// Document order key for sorting nodes and attributes (owner*2 + 1 for attrs, nodeOrder*2 for nodes)
@inline function docOrderKey(h: i32): i32 {
  if (h >= 0) return nodeDocOrder(h) << 1;
  const aid = decodeAttr(h);
  return (nodeDocOrder(attrOwner(aid)) << 1) | 1;
}

@inline function seenSlot(h: i32): i32 {
  if (h >= 0) return h;
  return MAX_NODES + decodeAttr(h);
}

// Compute string-value of a DOM node or attribute into TEXT_POOL; returns packed (off, len) via globals
let strResOff: i32 = 0;
let strResLen: i32 = 0;

function appendDescendantText(nodeId: i32): void {
  let cur = nodeFirstChild(nodeId);
  while (cur >= 0) {
    const k = nodeKind(cur);
    if (k == NK_TEXT || k == NK_CDATA) {
      const off = nodeNameOff(cur);
      const len = nodeNameLen(cur);
      for (let i: i32 = 0; i < len; i++) {
        poolPushByte(load<u8>(TEXT_POOL + <usize>(off + i)));
      }
    } else if (k == NK_ELEMENT) {
      appendDescendantText(cur);
    }
    cur = nodeNextSib(cur);
  }
}

export function nodeStringValue(h: i32): void {
  if (isAttrHandle(h)) {
    const aid = decodeAttr(h);
    strResOff = attrValOff(aid);
    strResLen = attrValLen(aid);
    return;
  }
  const k = nodeKind(h);
  if (k == NK_TEXT || k == NK_CDATA || k == NK_COMMENT || k == NK_PI) {
    strResOff = nodeNameOff(h);
    strResLen = nodeNameLen(h);
    return;
  }
  // Element or Document: concatenate descendant text nodes
  const start = textPtr;
  appendDescendantText(h);
  strResOff = start;
  strResLen = textPtr - start;
}

export function getStrResOff(): i32 { return strResOff; }
export function getStrResLen(): i32 { return strResLen; }

// Parse ASCII decimal/floating number from TEXT_POOL[off..off+len)
function parseNumberSlice(off: i32, len: i32): f64 {
  let i: i32 = 0;
  while (i < len) {
    const c = load<u8>(TEXT_POOL + <usize>(off + i));
    if (c == 32 || c == 9 || c == 10 || c == 13) i += 1;
    else break;
  }
  let end = len;
  while (end > i) {
    const c = load<u8>(TEXT_POOL + <usize>(off + end - 1));
    if (c == 32 || c == 9 || c == 10 || c == 13) end -= 1;
    else break;
  }
  if (i >= end) return NaN;
  let neg = false;
  if (load<u8>(TEXT_POOL + <usize>(off + i)) == 45) {
    neg = true;
    i += 1;
  }
  let intPart: f64 = 0.0;
  let fracPart: f64 = 0.0;
  let fracScale: f64 = 1.0;
  let inFrac = false;
  let digits: i32 = 0;
  while (i < end) {
    const c = <i32>load<u8>(TEXT_POOL + <usize>(off + i));
    if (c >= 48 && c <= 57) {
      digits += 1;
      if (!inFrac) intPart = intPart * 10.0 + <f64>(c - 48);
      else {
        fracScale *= 10.0;
        fracPart += <f64>(c - 48) / fracScale;
      }
    } else if (c == 46 && !inFrac) {
      inFrac = true;
    } else {
      return NaN;
    }
    i += 1;
  }
  if (digits == 0) return NaN;
  const v = intPart + fracPart;
  return neg ? -v : v;
}

function formatNumberToPool(v: f64): void {
  const start = textPtr;
  if (isNaN(v)) {
    poolPushByte(78); poolPushByte(97); poolPushByte(78);
    strResOff = start; strResLen = 3;
    return;
  }
  if (v == 0.0) {
    poolPushByte(48);
    strResOff = start; strResLen = 1;
    return;
  }
  let x = v;
  if (x < 0.0) {
    poolPushByte(45);
    x = -x;
  }
  const intV: i64 = <i64>Math.floor(x);
  const frac = x - <f64>intV;
  // Emit integer part
  if (intV == 0) {
    poolPushByte(48);
  } else {
    let tmp = intV;
    const dStart = textPtr;
    while (tmp > 0) {
      poolPushByte(<u8>(48 + <i32>(tmp % 10)));
      tmp = tmp / 10;
    }
    // Reverse integer digits
    let lo = dStart;
    let hi = textPtr - 1;
    while (lo < hi) {
      const t = load<u8>(TEXT_POOL + <usize>lo);
      store<u8>(TEXT_POOL + <usize>lo, load<u8>(TEXT_POOL + <usize>hi));
      store<u8>(TEXT_POOL + <usize>hi, t);
      lo += 1;
      hi -= 1;
    }
  }
  if (frac > 1e-9) {
    poolPushByte(46);
    let f = frac;
    let lastNonZero = textPtr;
    for (let d: i32 = 0; d < 4; d++) {
      f *= 10.0;
      const dig = <i32>Math.floor(f + 1e-9);
      f -= <f64>dig;
      poolPushByte(<u8>(48 + (dig % 10)));
      if ((dig % 10) != 0) lastNonZero = textPtr;
    }
    setTextPtr(lastNonZero);
  }
  strResOff = start;
  strResLen = textPtr - start;
}

export function toStringVal(vIdx: i32): void {
  const k = valKind(vIdx);
  if (k == VT_STRING) {
    strResOff = valA(vIdx);
    strResLen = valB(vIdx);
  } else if (k == VT_NODESET) {
    const cnt = valB(vIdx);
    if (cnt == 0) {
      strResOff = 0;
      strResLen = 0;
    } else {
      const firstHandle = load<i32>(NODESET_POOL + (<usize>valA(vIdx) << 2));
      nodeStringValue(firstHandle);
    }
  } else if (k == VT_BOOLEAN) {
    const start = textPtr;
    if (valA(vIdx) != 0) {
      poolPushByte(116); poolPushByte(114); poolPushByte(117); poolPushByte(101);
      strResOff = start; strResLen = 4;
    } else {
      poolPushByte(102); poolPushByte(97); poolPushByte(108); poolPushByte(115); poolPushByte(101);
      strResOff = start; strResLen = 5;
    }
  } else {
    formatNumberToPool(valNum(vIdx));
  }
}

export function toNumberVal(vIdx: i32): f64 {
  const k = valKind(vIdx);
  if (k == VT_NUMBER) return valNum(vIdx);
  if (k == VT_BOOLEAN) return valA(vIdx) != 0 ? 1.0 : 0.0;
  toStringVal(vIdx);
  return parseNumberSlice(strResOff, strResLen);
}

export function toBoolVal(vIdx: i32): bool {
  const k = valKind(vIdx);
  if (k == VT_BOOLEAN) return valA(vIdx) != 0;
  if (k == VT_NODESET) return valB(vIdx) > 0;
  if (k == VT_STRING) return valB(vIdx) > 0;
  const n = valNum(vIdx);
  return n != 0.0 && !isNaN(n);
}

// ---- Node Test Matching ----
function matchNodeTest(h: i32, axis: i32, ntKind: i32, prePack: i32, locPack: i32): bool {
  if (ntKind == NT_NODE) return true;

  if (isAttrHandle(h)) {
    if (axis != AX_ATTRIBUTE) return false;
    if (ntKind == NT_ANY) return true;
    const aid = decodeAttr(h);
    const pOff = unpackOff(prePack);
    const pLen = unpackLen(prePack);
    const lOff = unpackOff(locPack);
    const lLen = unpackLen(locPack);

    if (ntKind == NT_NS_ANY) {
      const nsIdx = lookupXPathNsPrefix(TEXT_POOL, pOff, pLen);
      if (nsIdx < 0) return false;
      const xp = XPATH_NS_MEM + <usize>(nsIdx * 16);
      return sliceEq(TEXT_POOL, attrNsOff(aid), attrNsLen(aid), TEXT_POOL, load<i32>(xp + 8), load<i32>(xp + 12));
    }
    if (ntKind == NT_NAME) {
      if (!sliceEq(TEXT_POOL, attrLocalOff(aid), attrLocalLen(aid), TEXT_POOL, lOff, lLen)) return false;
      if (pLen > 0) {
        const nsIdx = lookupXPathNsPrefix(TEXT_POOL, pOff, pLen);
        if (nsIdx < 0) return false;
        const xp = XPATH_NS_MEM + <usize>(nsIdx * 16);
        return sliceEq(TEXT_POOL, attrNsOff(aid), attrNsLen(aid), TEXT_POOL, load<i32>(xp + 8), load<i32>(xp + 12));
      }
      return attrNsLen(aid) == 0;
    }
    return false;
  }

  const k = nodeKind(h);
  if (ntKind == NT_TEXT) return k == NK_TEXT || k == NK_CDATA;
  if (ntKind == NT_COMMENT) return k == NK_COMMENT;
  if (ntKind == NT_PI) return k == NK_PI;

  // Principal node type for all non-attribute axes is ELEMENT
  if (k != NK_ELEMENT) return false;
  if (ntKind == NT_ANY) return true;

  const pOff = unpackOff(prePack);
  const pLen = unpackLen(prePack);
  const lOff = unpackOff(locPack);
  const lLen = unpackLen(locPack);

  if (ntKind == NT_NS_ANY) {
    const nsIdx = lookupXPathNsPrefix(TEXT_POOL, pOff, pLen);
    if (nsIdx < 0) return false;
    const xp = XPATH_NS_MEM + <usize>(nsIdx * 16);
    return sliceEq(TEXT_POOL, nodeNsOff(h), nodeNsLen(h), TEXT_POOL, load<i32>(xp + 8), load<i32>(xp + 12));
  }
  if (ntKind == NT_NAME) {
    if (!sliceEq(TEXT_POOL, nodeLocalOff(h), nodeLocalLen(h), TEXT_POOL, lOff, lLen)) return false;
    if (pLen > 0) {
      const nsIdx = lookupXPathNsPrefix(TEXT_POOL, pOff, pLen);
      if (nsIdx < 0) return false;
      const xp = XPATH_NS_MEM + <usize>(nsIdx * 16);
      return sliceEq(TEXT_POOL, nodeNsOff(h), nodeNsLen(h), TEXT_POOL, load<i32>(xp + 8), load<i32>(xp + 12));
    }
    // Unprefixed name test matches either no-namespace or default-namespace elements matching local name
    return true;
  }
  return false;
}

// ---- Axis Traversal Collectors ----
function collectDescendants(nodeId: i32, axis: i32, ntKind: i32, prePack: i32, locPack: i32): void {
  let child = nodeFirstChild(nodeId);
  while (child >= 0) {
    if (matchNodeTest(child, axis, ntKind, prePack, locPack)) {
      nsPoolPush(child);
    }
    if (nodeKind(child) == NK_ELEMENT || nodeKind(child) == NK_DOCUMENT) {
      collectDescendants(child, axis, ntKind, prePack, locPack);
    }
    child = nodeNextSib(child);
  }
}

function isReverseAxis(axis: i32): bool {
  return (
    axis == AX_ANCESTOR ||
    axis == AX_ANCESTOR_OR_SELF ||
    axis == AX_PRECEDING_SIBLING ||
    axis == AX_PRECEDING
  );
}

// Collect candidates along axis from single context handle into NODESET_POOL starting at current nsPoolPtr.
function collectAxis(ctx: i32, axis: i32, ntKind: i32, prePack: i32, locPack: i32): void {
  if (axis == AX_SELF) {
    if (matchNodeTest(ctx, axis, ntKind, prePack, locPack)) nsPoolPush(ctx);
    return;
  }

  if (axis == AX_PARENT) {
    const p = isAttrHandle(ctx) ? attrOwner(decodeAttr(ctx)) : nodeParent(ctx);
    if (p >= 0 && matchNodeTest(p, axis, ntKind, prePack, locPack)) nsPoolPush(p);
    return;
  }

  if (axis == AX_ANCESTOR || axis == AX_ANCESTOR_OR_SELF) {
    if (axis == AX_ANCESTOR_OR_SELF && matchNodeTest(ctx, axis, ntKind, prePack, locPack)) {
      nsPoolPush(ctx);
    }
    let cur = isAttrHandle(ctx) ? attrOwner(decodeAttr(ctx)) : nodeParent(ctx);
    while (cur >= 0) {
      if (matchNodeTest(cur, axis, ntKind, prePack, locPack)) nsPoolPush(cur);
      cur = nodeParent(cur);
    }
    return;
  }

  if (isAttrHandle(ctx)) {
    // Attributes have no children, attributes, or siblings
    return;
  }

  if (axis == AX_ATTRIBUTE) {
    if (nodeKind(ctx) != NK_ELEMENT) return;
    let aid = nodeFirstAttr(ctx);
    while (aid >= 0) {
      const ah = encodeAttr(aid);
      if (matchNodeTest(ah, axis, ntKind, prePack, locPack)) nsPoolPush(ah);
      aid = attrNext(aid);
    }
    return;
  }

  if (axis == AX_CHILD) {
    let ch = nodeFirstChild(ctx);
    while (ch >= 0) {
      if (matchNodeTest(ch, axis, ntKind, prePack, locPack)) nsPoolPush(ch);
      ch = nodeNextSib(ch);
    }
    return;
  }

  if (axis == AX_DESCENDANT || axis == AX_DESCENDANT_OR_SELF) {
    if (axis == AX_DESCENDANT_OR_SELF && matchNodeTest(ctx, axis, ntKind, prePack, locPack)) {
      nsPoolPush(ctx);
    }
    collectDescendants(ctx, axis, ntKind, prePack, locPack);
    return;
  }

  if (axis == AX_FOLLOWING_SIBLING) {
    let sib = nodeNextSib(ctx);
    while (sib >= 0) {
      if (matchNodeTest(sib, axis, ntKind, prePack, locPack)) nsPoolPush(sib);
      sib = nodeNextSib(sib);
    }
    return;
  }

  if (axis == AX_PRECEDING_SIBLING) {
    let sib = nodePrevSib(ctx);
    while (sib >= 0) {
      if (matchNodeTest(sib, axis, ntKind, prePack, locPack)) nsPoolPush(sib);
      sib = nodePrevSib(sib);
    }
    return;
  }

  if (axis == AX_FOLLOWING) {
    // All nodes in document order after ctx's subtree
    let cur = ctx;
    while (cur >= 0) {
      let sib = nodeNextSib(cur);
      while (sib >= 0) {
        if (matchNodeTest(sib, axis, ntKind, prePack, locPack)) nsPoolPush(sib);
        collectDescendants(sib, axis, ntKind, prePack, locPack);
        sib = nodeNextSib(sib);
      }
      cur = nodeParent(cur);
    }
    return;
  }

  if (axis == AX_PRECEDING) {
    // All nodes strictly before ctx (excluding ancestors), in reverse document order
    const ctxOrd = nodeDocOrder(ctx);
    const epoch = nextSeenEpoch();
    let anc = ctx;
    while (anc >= 0) {
      store<i32>(SEEN_STAMP + (<usize>anc << 2), epoch);
      anc = nodeParent(anc);
    }
    for (let id: i32 = ctxOrd - 1; id >= 1; id--) {
      if (load<i32>(SEEN_STAMP + (<usize>id << 2)) == epoch) continue;
      if (matchNodeTest(id, axis, ntKind, prePack, locPack)) nsPoolPush(id);
    }
    return;
  }

  if (axis == AX_NAMESPACE) {
    // Minimal namespace axis: emit self if element has namespace URI
    if (nodeKind(ctx) == NK_ELEMENT && nodeNsLen(ctx) > 0) {
      if (matchNodeTest(ctx, AX_SELF, ntKind, prePack, locPack)) nsPoolPush(ctx);
    }
  }
}

// Sort and deduplicate NODESET_POOL[start..start+count) in ascending document order.
// Returns new deduplicated count.
function sortAndDedupNodeSet(start: i32, count: i32): i32 {
  if (count <= 1) return count;
  // First deduplicate using O(1) epoch stamp
  const epoch = nextSeenEpoch();
  let writeIdx = start;
  for (let i: i32 = 0; i < count; i++) {
    const h = load<i32>(NODESET_POOL + (<usize>(start + i) << 2));
    const slot = seenSlot(h);
    if (load<i32>(SEEN_STAMP + (<usize>slot << 2)) != epoch) {
      store<i32>(SEEN_STAMP + (<usize>slot << 2), epoch);
      store<i32>(NODESET_POOL + (<usize>writeIdx << 2), h);
      writeIdx += 1;
    }
  }
  const uniqueCount = writeIdx - start;
  if (uniqueCount <= 1) return uniqueCount;

  // Shell sort by docOrderKey (fast, zero recursion, zero extra memory)
  let gap = uniqueCount >> 1;
  while (gap > 0) {
    for (let i: i32 = gap; i < uniqueCount; i++) {
      const h = load<i32>(NODESET_POOL + (<usize>(start + i) << 2));
      const key = docOrderKey(h);
      let j = i;
      while (j >= gap) {
        const prevH = load<i32>(NODESET_POOL + (<usize>(start + j - gap) << 2));
        if (docOrderKey(prevH) <= key) break;
        store<i32>(NODESET_POOL + (<usize>(start + j) << 2), prevH);
        j -= gap;
      }
      store<i32>(NODESET_POOL + (<usize>(start + j) << 2), h);
    }
    gap >>= 1;
  }
  return uniqueCount;
}

// Apply a chain of predicates to NODESET_POOL[setStart..setStart+setCount).
// Returns updated count (mutates slice in-place / copies survivors).
function applyPredicates(setStart: i32, setCount: i32, firstPred: i32, reverseOrder: bool): i32 {
  let pred = firstPred;
  let count = setCount;
  while (pred >= 0 && count > 0) {
    // Copy current candidate set so inner evaluation can safely append to NODESET_POOL
    const savedStart = nsPoolPtr;
    for (let i: i32 = 0; i < count; i++) {
      nsPoolPush(load<i32>(NODESET_POOL + (<usize>(setStart + i) << 2)));
    }
    let outCount: i32 = 0;
    for (let i: i32 = 0; i < count; i++) {
      const ctxNode = load<i32>(NODESET_POOL + (<usize>(savedStart + i) << 2));
      const pos1 = reverseOrder ? (count - i) : (i + 1);
      const savedSp = valSp;
      const savedPool = nsPoolPtr;
      const resIdx = evalExpr(pred, ctxNode, pos1, count);
      let keep = false;
      if (valKind(resIdx) == VT_NUMBER) {
        const n = valNum(resIdx);
        keep = !isNaN(n) && n == <f64>pos1;
      } else {
        keep = toBoolVal(resIdx);
      }
      valSp = savedSp;
      setNsPoolPtr(savedPool);
      if (keep) {
        store<i32>(NODESET_POOL + (<usize>(setStart + outCount) << 2), ctxNode);
        outCount += 1;
      }
    }
    setNsPoolPtr(savedStart);
    count = outCount;
    pred = astNext(pred);
  }
  return count;
}

// Evaluate a step chain starting from an initial node-set [inStart..inStart+inCount).
// Pushes resulting VT_NODESET onto value stack.
function evalStepChain(inStart: i32, inCount: i32, firstStep: i32): i32 {
  let curStart = inStart;
  let curCount = inCount;
  let step = firstStep;

  while (step >= 0 && curCount > 0) {
    const axis = astA(step);
    const ntKind = astB(step);
    const preds = astC(step);
    const prePack = astD(step);
    const locPack = astE(step);
    const rev = isReverseAxis(axis);

    const outStart = nsPoolPtr;
    for (let i: i32 = 0; i < curCount; i++) {
      const ctx = load<i32>(NODESET_POOL + (<usize>(curStart + i) << 2));
      const stepLocalStart = nsPoolPtr;
      collectAxis(ctx, axis, ntKind, prePack, locPack);
      let localCnt = nsPoolPtr - stepLocalStart;
      if (preds >= 0 && localCnt > 0) {
        // For reverse axes collected in reverse order, pos1 = i+1 naturally, so pass reverseOrder=false
        localCnt = applyPredicates(stepLocalStart, localCnt, preds, false);
        setNsPoolPtr(stepLocalStart + localCnt);
      }
    }
    const totalOut = nsPoolPtr - outStart;
    const deduped = sortAndDedupNodeSet(outStart, totalOut);
    setNsPoolPtr(outStart + deduped);
    curStart = outStart;
    curCount = deduped;
    step = astNext(step);
  }

  return pushVal(VT_NODESET, curStart, curCount, 0.0);
}

// ---- Comparison Helpers (XPath 1.0 Section 3.4) ----
function compareScalars(op: i32, lIdx: i32, rIdx: i32): bool {
  if (op == EX_EQ || op == EX_NEQ) {
    const lk = valKind(lIdx);
    const rk = valKind(rIdx);
    let eq = false;
    if (lk == VT_BOOLEAN || rk == VT_BOOLEAN) {
      eq = toBoolVal(lIdx) == toBoolVal(rIdx);
    } else if (lk == VT_NUMBER || rk == VT_NUMBER) {
      eq = toNumberVal(lIdx) == toNumberVal(rIdx);
    } else {
      toStringVal(lIdx);
      const aOff = strResOff;
      const aLen = strResLen;
      toStringVal(rIdx);
      eq = sliceEq(TEXT_POOL, aOff, aLen, TEXT_POOL, strResOff, strResLen);
    }
    return op == EX_EQ ? eq : !eq;
  }
  const ln = toNumberVal(lIdx);
  const rn = toNumberVal(rIdx);
  if (op == EX_LT) return ln < rn;
  if (op == EX_LE) return ln <= rn;
  if (op == EX_GT) return ln > rn;
  return ln >= rn;
}

function compareNodeStrWithVal(op: i32, nOff: i32, nLen: i32, vIdx: i32): bool {
  const vk = valKind(vIdx);
  if (op == EX_EQ || op == EX_NEQ) {
    let eq = false;
    if (vk == VT_NUMBER) {
      eq = parseNumberSlice(nOff, nLen) == valNum(vIdx);
    } else if (vk == VT_BOOLEAN) {
      eq = (nLen > 0) == (valA(vIdx) != 0);
    } else {
      toStringVal(vIdx);
      eq = sliceEq(TEXT_POOL, nOff, nLen, TEXT_POOL, strResOff, strResLen);
    }
    return op == EX_EQ ? eq : !eq;
  }
  const ln = parseNumberSlice(nOff, nLen);
  const rn = toNumberVal(vIdx);
  if (op == EX_LT) return ln < rn;
  if (op == EX_LE) return ln <= rn;
  if (op == EX_GT) return ln > rn;
  return ln >= rn;
}

function evalComparison(op: i32, lIdx: i32, rIdx: i32): bool {
  const lk = valKind(lIdx);
  const rk = valKind(rIdx);

  if (lk == VT_NODESET && rk == VT_NODESET) {
    const lStart = valA(lIdx);
    const lCnt = valB(lIdx);
    const rStart = valA(rIdx);
    const rCnt = valB(rIdx);
    for (let i: i32 = 0; i < lCnt; i++) {
      nodeStringValue(load<i32>(NODESET_POOL + (<usize>(lStart + i) << 2)));
      const aOff = strResOff;
      const aLen = strResLen;
      for (let j: i32 = 0; j < rCnt; j++) {
        nodeStringValue(load<i32>(NODESET_POOL + (<usize>(rStart + j) << 2)));
        if (op == EX_EQ || op == EX_NEQ) {
          const eq = sliceEq(TEXT_POOL, aOff, aLen, TEXT_POOL, strResOff, strResLen);
          if (op == EX_EQ ? eq : !eq) return true;
        } else {
          const ln = parseNumberSlice(aOff, aLen);
          const rn = parseNumberSlice(strResOff, strResLen);
          if (op == EX_LT && ln < rn) return true;
          if (op == EX_LE && ln <= rn) return true;
          if (op == EX_GT && ln > rn) return true;
          if (op == EX_GE && ln >= rn) return true;
        }
      }
    }
    return false;
  }

  if (lk == VT_NODESET) {
    if (rk == VT_BOOLEAN) {
      const b = valB(lIdx) > 0;
      const rb = valA(rIdx) != 0;
      return op == EX_EQ ? (b == rb) : (op == EX_NEQ ? (b != rb) : compareScalars(op, lIdx, rIdx));
    }
    const lStart = valA(lIdx);
    const lCnt = valB(lIdx);
    for (let i: i32 = 0; i < lCnt; i++) {
      nodeStringValue(load<i32>(NODESET_POOL + (<usize>(lStart + i) << 2)));
      if (compareNodeStrWithVal(op, strResOff, strResLen, rIdx)) return true;
    }
    return false;
  }

  if (rk == VT_NODESET) {
    // Flip relational operator when node-set is on the right
    let flipped = op;
    if (op == EX_LT) flipped = EX_GT;
    else if (op == EX_LE) flipped = EX_GE;
    else if (op == EX_GT) flipped = EX_LT;
    else if (op == EX_GE) flipped = EX_LE;
    return evalComparison(flipped, rIdx, lIdx);
  }

  return compareScalars(op, lIdx, rIdx);
}

// ---- Built-in XPath 1.0 Function Dispatch ----
function evalFunction(fnId: i32, firstArg: i32, argCount: i32, ctx: i32, pos1: i32, lastCnt: i32): i32 {
  if (fnId == FN_POSITION) return pushVal(VT_NUMBER, 0, 0, <f64>pos1);
  if (fnId == FN_LAST) return pushVal(VT_NUMBER, 0, 0, <f64>lastCnt);
  if (fnId == FN_TRUE) return pushVal(VT_BOOLEAN, 1, 0, 0.0);
  if (fnId == FN_FALSE) return pushVal(VT_BOOLEAN, 0, 0, 0.0);

  if (fnId == FN_COUNT) {
    if (argCount < 1) return pushVal(VT_NUMBER, 0, 0, 0.0);
    const a = evalExpr(firstArg, ctx, pos1, lastCnt);
    const cnt = valKind(a) == VT_NODESET ? valB(a) : 0;
    return pushVal(VT_NUMBER, 0, 0, <f64>cnt);
  }

  if (fnId == FN_SUM) {
    if (argCount < 1) return pushVal(VT_NUMBER, 0, 0, 0.0);
    const a = evalExpr(firstArg, ctx, pos1, lastCnt);
    let total: f64 = 0.0;
    if (valKind(a) == VT_NODESET) {
      const st = valA(a);
      const cnt = valB(a);
      for (let i: i32 = 0; i < cnt; i++) {
        nodeStringValue(load<i32>(NODESET_POOL + (<usize>(st + i) << 2)));
        total += parseNumberSlice(strResOff, strResLen);
      }
    }
    return pushVal(VT_NUMBER, 0, 0, total);
  }

  if (fnId == FN_LOCAL_NAME || fnId == FN_NAME || fnId == FN_NAMESPACE_URI) {
    let target = ctx;
    if (argCount >= 1) {
      const a = evalExpr(firstArg, ctx, pos1, lastCnt);
      if (valKind(a) == VT_NODESET) {
        if (valB(a) == 0) return pushVal(VT_STRING, 0, 0, 0.0);
        target = load<i32>(NODESET_POOL + (<usize>valA(a) << 2));
      }
    }
    if (isAttrHandle(target)) {
      const aid = decodeAttr(target);
      if (fnId == FN_LOCAL_NAME) return pushVal(VT_STRING, attrLocalOff(aid), attrLocalLen(aid), 0.0);
      if (fnId == FN_NAMESPACE_URI) return pushVal(VT_STRING, attrNsOff(aid), attrNsLen(aid), 0.0);
      if (attrPrefixLen(aid) > 0) {
        const start = textPtr;
        poolAppendSlice(TEXT_POOL, attrPrefixOff(aid), attrPrefixLen(aid));
        poolPushByte(58);
        poolAppendSlice(TEXT_POOL, attrLocalOff(aid), attrLocalLen(aid));
        return pushVal(VT_STRING, start, textPtr - start, 0.0);
      }
      return pushVal(VT_STRING, attrLocalOff(aid), attrLocalLen(aid), 0.0);
    }
    const k = nodeKind(target);
    if (k != NK_ELEMENT && k != NK_PI) return pushVal(VT_STRING, 0, 0, 0.0);
    if (fnId == FN_LOCAL_NAME) return pushVal(VT_STRING, nodeLocalOff(target), nodeLocalLen(target), 0.0);
    if (fnId == FN_NAMESPACE_URI) return pushVal(VT_STRING, nodeNsOff(target), nodeNsLen(target), 0.0);
    return pushVal(VT_STRING, nodeNameOff(target), nodeNameLen(target), 0.0);
  }

  if (fnId == FN_STRING) {
    if (argCount == 0) {
      nodeStringValue(ctx);
      return pushVal(VT_STRING, strResOff, strResLen, 0.0);
    }
    const a = evalExpr(firstArg, ctx, pos1, lastCnt);
    toStringVal(a);
    return pushVal(VT_STRING, strResOff, strResLen, 0.0);
  }

  if (fnId == FN_STRING_LENGTH) {
    if (argCount == 0) {
      nodeStringValue(ctx);
      return pushVal(VT_NUMBER, 0, 0, <f64>strResLen);
    }
    const a = evalExpr(firstArg, ctx, pos1, lastCnt);
    toStringVal(a);
    return pushVal(VT_NUMBER, 0, 0, <f64>strResLen);
  }

  if (fnId == FN_NORMALIZE_SPACE) {
    if (argCount == 0) {
      nodeStringValue(ctx);
    } else {
      const a = evalExpr(firstArg, ctx, pos1, lastCnt);
      toStringVal(a);
    }
    const inOff = strResOff;
    const inLen = strResLen;
    const outStart = textPtr;
    let pendingSpace = false;
    let emittedAny = false;
    for (let i: i32 = 0; i < inLen; i++) {
      const c = load<u8>(TEXT_POOL + <usize>(inOff + i));
      if (c == 32 || c == 9 || c == 10 || c == 13) {
        if (emittedAny) pendingSpace = true;
      } else {
        if (pendingSpace) {
          poolPushByte(32);
          pendingSpace = false;
        }
        poolPushByte(c);
        emittedAny = true;
      }
    }
    return pushVal(VT_STRING, outStart, textPtr - outStart, 0.0);
  }

  if (fnId == FN_CONCAT) {
    const outStart = textPtr;
    let arg = firstArg;
    // Evaluate each arg and append bytes directly
    while (arg >= 0) {
      const v = evalExpr(arg, ctx, pos1, lastCnt);
      toStringVal(v);
      const sOff = strResOff;
      const sLen = strResLen;
      for (let i: i32 = 0; i < sLen; i++) {
        poolPushByte(load<u8>(TEXT_POOL + <usize>(sOff + i)));
      }
      arg = astNext(arg);
    }
    return pushVal(VT_STRING, outStart, textPtr - outStart, 0.0);
  }

  if (fnId == FN_STARTS_WITH || fnId == FN_CONTAINS) {
    if (argCount < 2) return pushVal(VT_BOOLEAN, 0, 0, 0.0);
    const a = evalExpr(firstArg, ctx, pos1, lastCnt);
    toStringVal(a);
    const hOff = strResOff;
    const hLen = strResLen;
    const b = evalExpr(astNext(firstArg), ctx, pos1, lastCnt);
    toStringVal(b);
    const nOff = strResOff;
    const nLen = strResLen;
    if (nLen == 0) return pushVal(VT_BOOLEAN, 1, 0, 0.0);
    if (nLen > hLen) return pushVal(VT_BOOLEAN, 0, 0, 0.0);
    if (fnId == FN_STARTS_WITH) {
      const ok = sliceEq(TEXT_POOL, hOff, nLen, TEXT_POOL, nOff, nLen);
      return pushVal(VT_BOOLEAN, ok ? 1 : 0, 0, 0.0);
    }
    for (let i: i32 = 0; i <= hLen - nLen; i++) {
      if (sliceEq(TEXT_POOL, hOff + i, nLen, TEXT_POOL, nOff, nLen)) {
        return pushVal(VT_BOOLEAN, 1, 0, 0.0);
      }
    }
    return pushVal(VT_BOOLEAN, 0, 0, 0.0);
  }

  if (fnId == FN_SUBSTRING) {
    if (argCount < 2) return pushVal(VT_STRING, 0, 0, 0.0);
    const a = evalExpr(firstArg, ctx, pos1, lastCnt);
    toStringVal(a);
    const sOff = strResOff;
    const sLen = strResLen;
    const arg2 = astNext(firstArg);
    const startNum = Math.round(toNumberVal(evalExpr(arg2, ctx, pos1, lastCnt)));
    let startIdx: i32 = isNaN(startNum) ? sLen : (<i32>startNum - 1);
    let endIdx: i32 = sLen;
    if (argCount >= 3) {
      const arg3 = astNext(arg2);
      const lenNum = Math.round(toNumberVal(evalExpr(arg3, ctx, pos1, lastCnt)));
      if (isNaN(lenNum)) endIdx = startIdx;
      else endIdx = startIdx + <i32>lenNum;
    }
    if (startIdx < 0) startIdx = 0;
    if (endIdx > sLen) endIdx = sLen;
    if (startIdx >= endIdx) return pushVal(VT_STRING, 0, 0, 0.0);
    return pushVal(VT_STRING, sOff + startIdx, endIdx - startIdx, 0.0);
  }

  if (fnId == FN_BOOLEAN) {
    if (argCount < 1) return pushVal(VT_BOOLEAN, 0, 0, 0.0);
    const a = evalExpr(firstArg, ctx, pos1, lastCnt);
    return pushVal(VT_BOOLEAN, toBoolVal(a) ? 1 : 0, 0, 0.0);
  }

  if (fnId == FN_NOT) {
    if (argCount < 1) return pushVal(VT_BOOLEAN, 1, 0, 0.0);
    const a = evalExpr(firstArg, ctx, pos1, lastCnt);
    return pushVal(VT_BOOLEAN, toBoolVal(a) ? 0 : 1, 0, 0.0);
  }

  if (fnId == FN_NUMBER) {
    if (argCount == 0) {
      nodeStringValue(ctx);
      return pushVal(VT_NUMBER, 0, 0, parseNumberSlice(strResOff, strResLen));
    }
    const a = evalExpr(firstArg, ctx, pos1, lastCnt);
    return pushVal(VT_NUMBER, 0, 0, toNumberVal(a));
  }

  if (fnId == FN_FLOOR || fnId == FN_CEILING || fnId == FN_ROUND) {
    if (argCount < 1) return pushVal(VT_NUMBER, 0, 0, NaN);
    const n = toNumberVal(evalExpr(firstArg, ctx, pos1, lastCnt));
    if (fnId == FN_FLOOR) return pushVal(VT_NUMBER, 0, 0, Math.floor(n));
    if (fnId == FN_CEILING) return pushVal(VT_NUMBER, 0, 0, Math.ceil(n));
    return pushVal(VT_NUMBER, 0, 0, Math.floor(n + 0.5));
  }

  return pushVal(VT_BOOLEAN, 0, 0, 0.0);
}

// ---- Main Recursive Expression Evaluator ----
export function evalExpr(astId: i32, ctx: i32, pos1: i32, lastCnt: i32): i32 {
  const k = astKind(astId);

  if (k == EX_LITERAL) {
    return pushVal(VT_STRING, astA(astId), astB(astId), 0.0);
  }
  if (k == EX_NUMBER) {
    return pushVal(VT_NUMBER, 0, 0, astNum(astId));
  }
  if (k == EX_FUNC) {
    return evalFunction(astA(astId), astB(astId), astC(astId), ctx, pos1, lastCnt);
  }

  if (k == EX_PATH) {
    const isAbs = astA(astId) != 0;
    const firstStep = astB(astId);
    const seedStart = nsPoolPtr;
    nsPoolPush(isAbs ? 0 : ctx);
    if (firstStep < 0) {
      return pushVal(VT_NODESET, seedStart, 1, 0.0);
    }
    return evalStepChain(seedStart, 1, firstStep);
  }

  if (k == EX_FILTER) {
    const baseVal = evalExpr(astA(astId), ctx, pos1, lastCnt);
    const preds = astB(astId);
    const tailSteps = astC(astId);
    if (valKind(baseVal) != VT_NODESET) return baseVal;
    let st = valA(baseVal);
    let cnt = valB(baseVal);
    if (preds >= 0 && cnt > 0) {
      cnt = applyPredicates(st, cnt, preds, false);
    }
    if (tailSteps >= 0) {
      return evalStepChain(st, cnt, tailSteps);
    }
    return pushVal(VT_NODESET, st, cnt, 0.0);
  }

  if (k == EX_UNION) {
    const l = evalExpr(astA(astId), ctx, pos1, lastCnt);
    const r = evalExpr(astB(astId), ctx, pos1, lastCnt);
    const outStart = nsPoolPtr;
    if (valKind(l) == VT_NODESET) {
      const ls = valA(l);
      const lc = valB(l);
      for (let i: i32 = 0; i < lc; i++) {
        nsPoolPush(load<i32>(NODESET_POOL + (<usize>(ls + i) << 2)));
      }
    }
    if (valKind(r) == VT_NODESET) {
      const rs = valA(r);
      const rc = valB(r);
      for (let i: i32 = 0; i < rc; i++) {
        nsPoolPush(load<i32>(NODESET_POOL + (<usize>(rs + i) << 2)));
      }
    }
    const deduped = sortAndDedupNodeSet(outStart, nsPoolPtr - outStart);
    setNsPoolPtr(outStart + deduped);
    return pushVal(VT_NODESET, outStart, deduped, 0.0);
  }

  if (k == EX_OR) {
    const l = evalExpr(astA(astId), ctx, pos1, lastCnt);
    if (toBoolVal(l)) return pushVal(VT_BOOLEAN, 1, 0, 0.0);
    const r = evalExpr(astB(astId), ctx, pos1, lastCnt);
    return pushVal(VT_BOOLEAN, toBoolVal(r) ? 1 : 0, 0, 0.0);
  }

  if (k == EX_AND) {
    const l = evalExpr(astA(astId), ctx, pos1, lastCnt);
    if (!toBoolVal(l)) return pushVal(VT_BOOLEAN, 0, 0, 0.0);
    const r = evalExpr(astB(astId), ctx, pos1, lastCnt);
    return pushVal(VT_BOOLEAN, toBoolVal(r) ? 1 : 0, 0, 0.0);
  }

  if (k == EX_EQ || k == EX_NEQ || k == EX_LT || k == EX_LE || k == EX_GT || k == EX_GE) {
    const l = evalExpr(astA(astId), ctx, pos1, lastCnt);
    const r = evalExpr(astB(astId), ctx, pos1, lastCnt);
    return pushVal(VT_BOOLEAN, evalComparison(k, l, r) ? 1 : 0, 0, 0.0);
  }

  if (k == EX_NEG) {
    const v = toNumberVal(evalExpr(astA(astId), ctx, pos1, lastCnt));
    return pushVal(VT_NUMBER, 0, 0, -v);
  }

  if (k == EX_ADD || k == EX_SUB || k == EX_MUL || k == EX_DIV || k == EX_MOD) {
    const ln = toNumberVal(evalExpr(astA(astId), ctx, pos1, lastCnt));
    const rn = toNumberVal(evalExpr(astB(astId), ctx, pos1, lastCnt));
    if (k == EX_ADD) return pushVal(VT_NUMBER, 0, 0, ln + rn);
    if (k == EX_SUB) return pushVal(VT_NUMBER, 0, 0, ln - rn);
    if (k == EX_MUL) return pushVal(VT_NUMBER, 0, 0, ln * rn);
    if (k == EX_DIV) return pushVal(VT_NUMBER, 0, 0, ln / rn);
    return pushVal(VT_NUMBER, 0, 0, ln % rn);
  }

  return pushVal(VT_BOOLEAN, 0, 0, 0.0);
}
