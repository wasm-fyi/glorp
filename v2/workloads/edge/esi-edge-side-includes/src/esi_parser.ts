import {
  allocNode,
  appendChild,
  bytesEqualCI,
  NODE_ATTEMPT,
  NODE_CHOOSE,
  NODE_EXCEPT,
  NODE_INCLUDE,
  NODE_INLINE,
  NODE_OTHERWISE,
  NODE_REMOVE,
  NODE_ROOT,
  NODE_TEXT,
  NODE_TRY,
  NODE_VARS,
  NODE_WHEN,
  setNodeField,
  srcBuf,
  srcLen,
  tempBuf,
  writeAsciiToBuf,
} from "./buffers";

function isWS(c: u8): bool {
  return c == 32 || c == 9 || c == 10 || c == 13;
}

function matchLitAt(pos: i32, lit: string): bool {
  const n = lit.length;
  if (pos + n > srcLen) return false;
  for (let i = 0; i < n; i++) {
    let a = load<u8>(srcBuf + <usize>(pos + i));
    let b = <u8>lit.charCodeAt(i);
    if (a >= 65 && a <= 90) a += 32;
    if (b >= 65 && b <= 90) b += 32;
    if (a != b) return false;
  }
  return true;
}

function findNextEsiOrComment(pos: i32): i32 {
  let i = pos;
  while (i < srcLen) {
    if (load<u8>(srcBuf + <usize>i) == 60) { // '<'
      if (matchLitAt(i, "<esi:") || matchLitAt(i, "</esi:") || matchLitAt(i, "<!--esi") || matchLitAt(i, "-->")) {
        return i;
      }
    } else if (load<u8>(srcBuf + <usize>i) == 45) { // '-'
      if (matchLitAt(i, "-->")) {
        return i;
      }
    }
    i++;
  }
  return srcLen;
}

// Parse attributes inside <esi:tag ... > returning [tagEndPos, selfClosing]
// Stores extracted src/test/name, alt/fetchable, onerror into node fields s0/e0, s1/e1, s2/e2, flags
function parseAttributes(pos: i32, node: i32): i32 {
  let i = pos;
  const kwSrc = writeAsciiToBuf(tempBuf, "src");
  const kwAlt = writeAsciiToBuf(tempBuf + 16, "alt");
  const kwOnErr = writeAsciiToBuf(tempBuf + 32, "onerror");
  const kwTest = writeAsciiToBuf(tempBuf + 48, "test");
  const kwName = writeAsciiToBuf(tempBuf + 64, "name");
  const kwCont = writeAsciiToBuf(tempBuf + 80, "continue");
  const kwText = writeAsciiToBuf(tempBuf + 96, "text");

  while (i < srcLen) {
    while (i < srcLen && isWS(load<u8>(srcBuf + <usize>i))) i++;
    if (i >= srcLen) break;
    const ch = load<u8>(srcBuf + <usize>i);
    if (ch == 62) { // '>'
      return i + 1;
    }
    if (ch == 47 && i + 1 < srcLen && load<u8>(srcBuf + <usize>(i + 1)) == 62) { // '/>'
      setNodeField(node, 7, getNodeField_flags(node) | 1);
      return i + 2;
    }

    const nameStart = i;
    while (i < srcLen) {
      const c = load<u8>(srcBuf + <usize>i);
      if (isWS(c) || c == 61 || c == 62 || c == 47) break;
      i++;
    }
    const nameLen = i - nameStart;
    while (i < srcLen && isWS(load<u8>(srcBuf + <usize>i))) i++;

    let valStart = 0;
    let valEnd = 0;
    if (i < srcLen && load<u8>(srcBuf + <usize>i) == 61) { // '='
      i++;
      while (i < srcLen && isWS(load<u8>(srcBuf + <usize>i))) i++;
      if (i < srcLen && (load<u8>(srcBuf + <usize>i) == 34 || load<u8>(srcBuf + <usize>i) == 39)) {
        const quote = load<u8>(srcBuf + <usize>i);
        i++;
        valStart = i;
        while (i < srcLen && load<u8>(srcBuf + <usize>i) != quote) i++;
        valEnd = i;
        if (i < srcLen) i++;
      } else {
        valStart = i;
        while (i < srcLen && !isWS(load<u8>(srcBuf + <usize>i)) && load<u8>(srcBuf + <usize>i) != 62) i++;
        valEnd = i;
      }
    }

    const nPtr = srcBuf + <usize>nameStart;
    if (bytesEqualCI(nPtr, nameLen, tempBuf, kwSrc) ||
        bytesEqualCI(nPtr, nameLen, tempBuf + 48, kwTest) ||
        bytesEqualCI(nPtr, nameLen, tempBuf + 64, kwName) ||
        bytesEqualCI(nPtr, nameLen, tempBuf + 96, kwText)) {
      setNodeField(node, 1, valStart);
      setNodeField(node, 2, valEnd);
    } else if (bytesEqualCI(nPtr, nameLen, tempBuf + 16, kwAlt)) {
      setNodeField(node, 3, valStart);
      setNodeField(node, 4, valEnd);
    } else if (bytesEqualCI(nPtr, nameLen, tempBuf + 32, kwOnErr)) {
      setNodeField(node, 5, valStart);
      setNodeField(node, 6, valEnd);
      if (bytesEqualCI(srcBuf + <usize>valStart, valEnd - valStart, tempBuf + 80, kwCont)) {
        setNodeField(node, 7, getNodeField_flags(node) | 2);
      }
    }
  }
  return i;
}

import { getNodeField } from "./buffers";
function getNodeField_flags(node: i32): i32 {
  return getNodeField(node, 7);
}

function classifyTag(pos: i32, len: i32): i32 {
  const ptr = srcBuf + <usize>pos;
  const l0 = writeAsciiToBuf(tempBuf + 128, "include");
  if (bytesEqualCI(ptr, len, tempBuf + 128, l0)) return NODE_INCLUDE;
  const l1 = writeAsciiToBuf(tempBuf + 128, "choose");
  if (bytesEqualCI(ptr, len, tempBuf + 128, l1)) return NODE_CHOOSE;
  const l2 = writeAsciiToBuf(tempBuf + 128, "when");
  if (bytesEqualCI(ptr, len, tempBuf + 128, l2)) return NODE_WHEN;
  const l3 = writeAsciiToBuf(tempBuf + 128, "otherwise");
  if (bytesEqualCI(ptr, len, tempBuf + 128, l3)) return NODE_OTHERWISE;
  const l4 = writeAsciiToBuf(tempBuf + 128, "try");
  if (bytesEqualCI(ptr, len, tempBuf + 128, l4)) return NODE_TRY;
  const l5 = writeAsciiToBuf(tempBuf + 128, "attempt");
  if (bytesEqualCI(ptr, len, tempBuf + 128, l5)) return NODE_ATTEMPT;
  const l6 = writeAsciiToBuf(tempBuf + 128, "except");
  if (bytesEqualCI(ptr, len, tempBuf + 128, l6)) return NODE_EXCEPT;
  const l7 = writeAsciiToBuf(tempBuf + 128, "remove");
  if (bytesEqualCI(ptr, len, tempBuf + 128, l7)) return NODE_REMOVE;
  const l8 = writeAsciiToBuf(tempBuf + 128, "vars");
  if (bytesEqualCI(ptr, len, tempBuf + 128, l8)) return NODE_VARS;
  const l9 = writeAsciiToBuf(tempBuf + 128, "inline");
  if (bytesEqualCI(ptr, len, tempBuf + 128, l9)) return NODE_INLINE;
  return -1;
}

function parseBlock(parent: i32, startPos: i32, stopTagKind: i32, inComment: bool): i32 {
  let pos = startPos;
  while (pos < srcLen) {
    const nxt = findNextEsiOrComment(pos);
    if (nxt > pos) {
      const txt = allocNode(NODE_TEXT);
      setNodeField(txt, 1, pos);
      setNodeField(txt, 2, nxt);
      appendChild(parent, txt);
      pos = nxt;
    }
    if (pos >= srcLen) break;

    // Close of <!--esi ... -->
    if (inComment && matchLitAt(pos, "-->")) {
      return pos + 3;
    }
    if (matchLitAt(pos, "-->")) {
      const txt = allocNode(NODE_TEXT);
      setNodeField(txt, 1, pos);
      setNodeField(txt, 2, pos + 3);
      appendChild(parent, txt);
      pos += 3;
      continue;
    }

    // Open <!--esi
    if (matchLitAt(pos, "<!--esi")) {
      pos = parseBlock(parent, pos + 7, -1, true);
      continue;
    }

    // Closing </esi:...>
    if (matchLitAt(pos, "</esi:")) {
      let i = pos + 6;
      const tStart = i;
      while (i < srcLen && load<u8>(srcBuf + <usize>i) != 62 && !isWS(load<u8>(srcBuf + <usize>i))) i++;
      const tKind = classifyTag(tStart, i - tStart);
      while (i < srcLen && load<u8>(srcBuf + <usize>i) != 62) i++;
      if (i < srcLen) i++;
      if (tKind == stopTagKind) {
        return i;
      }
      pos = i;
      continue;
    }

    // Opening <esi:...>
    if (matchLitAt(pos, "<esi:")) {
      let i = pos + 5;
      const tStart = i;
      while (i < srcLen && !isWS(load<u8>(srcBuf + <usize>i)) && load<u8>(srcBuf + <usize>i) != 62 && load<u8>(srcBuf + <usize>i) != 47) {
        i++;
      }
      const tKind = classifyTag(tStart, i - tStart);
      if (tKind < 0) {
        // Skip comment/unknown esi tag like <esi:comment .../>
        while (i < srcLen && load<u8>(srcBuf + <usize>i) != 62) i++;
        if (i < srcLen) i++;
        pos = i;
        continue;
      }

      const node = allocNode(tKind);
      pos = parseAttributes(i, node);
      const selfClosing = (getNodeField(node, 7) & 1) != 0;

      if (tKind == NODE_REMOVE) {
        // Skip until </esi:remove> unless self-closing
        if (!selfClosing) {
          while (pos < srcLen && !matchLitAt(pos, "</esi:remove>")) pos++;
          if (matchLitAt(pos, "</esi:remove>")) pos += 13;
        }
        // Still attach empty remove node to track AST count
        appendChild(parent, node);
        continue;
      }

      if (tKind == NODE_INLINE && !selfClosing) {
        const bodyStart = pos;
        while (pos < srcLen && !matchLitAt(pos, "</esi:inline>")) pos++;
        setNodeField(node, 3, bodyStart);
        setNodeField(node, 4, pos);
        if (matchLitAt(pos, "</esi:inline>")) pos += 13;
        appendChild(parent, node);
        continue;
      }

      appendChild(parent, node);
      if (!selfClosing && tKind != NODE_INCLUDE) {
        pos = parseBlock(node, pos, tKind, false);
      }
      continue;
    }

    pos++;
  }
  return pos;
}

export function parseEsiDocument(): i32 {
  const root = allocNode(NODE_ROOT);
  parseBlock(root, 0, -1, false);
  return root;
}
