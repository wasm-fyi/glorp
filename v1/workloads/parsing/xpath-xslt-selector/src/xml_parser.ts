// Well-formed XML 1.0 + Namespaces 1.0 parser with entity expansion into static arenas.
import {
  XML_BUF,
  TEXT_POOL,
  NS_MEM,
  NS_STRIDE,
  NK_DOCUMENT,
  NK_ELEMENT,
  NK_TEXT,
  NK_COMMENT,
  NK_PI,
  NK_CDATA,
  xmlLen,
  textPtr,
  allocNode,
  allocAttr,
  setNodeName,
  setNodeNs,
  nodeParent,
  nodeNameOff,
  nodeNameLen,
  nodeDepth,
  pushNsBinding,
  popNsBindingsAtDepth,
  lookupNsPrefix,
  poolPushByte,
  poolAppendSlice,
  sliceEq,
  sliceEqLit,
} from "./arena";

// Temporary staging for attributes on the current start-tag before namespace resolution
// Up to 64 attributes per element; each entry: 6 x i32 = 24 bytes
// +0: preOff, +4: preLen, +8: locOff, +12: locLen, +16: valOff, +20: valLen
const STAGED_ATTR_MAX: i32 = 64;
const STAGED_ATTR_MEM: usize = memory.data(STAGED_ATTR_MAX * 24);

let pos: i32 = 0;
let parseErrors: i32 = 0;
let entitiesExpanded: i32 = 0;

@inline function peek(offset: i32 = 0): i32 {
  const idx = pos + offset;
  if (idx >= xmlLen) return -1;
  return <i32>load<u8>(XML_BUF + <usize>idx);
}

@inline function isXmlSpace(c: i32): bool {
  return c == 32 || c == 9 || c == 10 || c == 13;
}

@inline function isNameStart(c: i32): bool {
  return (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95 || c == 58 || c >= 128;
}

@inline function isNameChar(c: i32): bool {
  return isNameStart(c) || (c >= 48 && c <= 57) || c == 45 || c == 46;
}

function skipWs(): void {
  while (pos < xmlLen && isXmlSpace(<i32>load<u8>(XML_BUF + <usize>pos))) {
    pos += 1;
  }
}

function matchLit(s: string): bool {
  const n = s.length;
  if (pos + n > xmlLen) return false;
  const p = changetype<usize>(s);
  for (let i: i32 = 0; i < n; i++) {
    if (load<u8>(XML_BUF + <usize>(pos + i)) != <u8>(load<u16>(p + (<usize>i << 1)) & 0xff)) {
      return false;
    }
  }
  return true;
}

function emitUtf8(cp: i32): void {
  if (cp <= 0x7f) {
    poolPushByte(<u8>cp);
  } else if (cp <= 0x7ff) {
    poolPushByte(<u8>(0xc0 | (cp >> 6)));
    poolPushByte(<u8>(0x80 | (cp & 0x3f)));
  } else if (cp <= 0xffff) {
    poolPushByte(<u8>(0xe0 | (cp >> 12)));
    poolPushByte(<u8>(0x80 | ((cp >> 6) & 0x3f)));
    poolPushByte(<u8>(0x80 | (cp & 0x3f)));
  } else if (cp <= 0x10ffff) {
    poolPushByte(<u8>(0xf0 | (cp >> 18)));
    poolPushByte(<u8>(0x80 | ((cp >> 12) & 0x3f)));
    poolPushByte(<u8>(0x80 | ((cp >> 6) & 0x3f)));
    poolPushByte(<u8>(0x80 | (cp & 0x3f)));
  } else {
    poolPushByte(63); // '?'
  }
}

// Expand XML entity starting at '&' (pos points to '&'). Advances pos past ';'.
function expandEntity(): void {
  pos += 1; // skip '&'
  const start = pos;
  while (pos < xmlLen && load<u8>(XML_BUF + <usize>pos) != 59) {
    pos += 1;
  }
  const len = pos - start;
  if (pos < xmlLen && load<u8>(XML_BUF + <usize>pos) == 59) {
    pos += 1; // skip ';'
  } else {
    parseErrors += 1;
    poolPushByte(38);
    return;
  }
  if (len <= 0) {
    parseErrors += 1;
    return;
  }
  entitiesExpanded += 1;
  if (load<u8>(XML_BUF + <usize>start) == 35) {
    // Numeric character reference: &#NNN; or &#xHHH;
    let cp: i32 = 0;
    if (len >= 2 && (load<u8>(XML_BUF + <usize>(start + 1)) == 120 || load<u8>(XML_BUF + <usize>(start + 1)) == 88)) {
      for (let i: i32 = 2; i < len; i++) {
        const c = <i32>load<u8>(XML_BUF + <usize>(start + i));
        let d: i32 = 0;
        if (c >= 48 && c <= 57) d = c - 48;
        else if (c >= 65 && c <= 70) d = c - 55;
        else if (c >= 97 && c <= 102) d = c - 87;
        else { parseErrors += 1; break; }
        cp = (cp << 4) | d;
      }
    } else {
      for (let i: i32 = 1; i < len; i++) {
        const c = <i32>load<u8>(XML_BUF + <usize>(start + i));
        if (c < 48 || c > 57) { parseErrors += 1; break; }
        cp = cp * 10 + (c - 48);
      }
    }
    emitUtf8(cp);
    return;
  }

  if (sliceEqLit(XML_BUF, start, len, "amp")) poolPushByte(38);
  else if (sliceEqLit(XML_BUF, start, len, "lt")) poolPushByte(60);
  else if (sliceEqLit(XML_BUF, start, len, "gt")) poolPushByte(62);
  else if (sliceEqLit(XML_BUF, start, len, "quot")) poolPushByte(34);
  else if (sliceEqLit(XML_BUF, start, len, "apos")) poolPushByte(39);
  else {
    // Unknown entity reference: preserve verbatim and count
    poolPushByte(38);
    for (let i: i32 = 0; i < len; i++) {
      poolPushByte(load<u8>(XML_BUF + <usize>(start + i)));
    }
    poolPushByte(59);
  }
}

// Parse an XML QName; writes offsets into temp globals
let qFullOff: i32 = 0;
let qFullLen: i32 = 0;
let qPreOff: i32 = -1;
let qPreLen: i32 = 0;
let qLocOff: i32 = 0;
let qLocLen: i32 = 0;

function parseQName(): bool {
  const start = pos;
  if (pos >= xmlLen || !isNameStart(<i32>load<u8>(XML_BUF + <usize>pos))) {
    return false;
  }
  let colonIdx: i32 = -1;
  while (pos < xmlLen && isNameChar(<i32>load<u8>(XML_BUF + <usize>pos))) {
    if (load<u8>(XML_BUF + <usize>pos) == 58 && colonIdx < 0) {
      colonIdx = pos;
    }
    pos += 1;
  }
  const totalLen = pos - start;
  const poolOff = poolAppendSlice(XML_BUF, start, totalLen);
  qFullOff = poolOff;
  qFullLen = totalLen;
  if (colonIdx >= 0) {
    const pLen = colonIdx - start;
    qPreOff = poolOff;
    qPreLen = pLen;
    qLocOff = poolOff + pLen + 1;
    qLocLen = totalLen - pLen - 1;
  } else {
    qPreOff = -1;
    qPreLen = 0;
    qLocOff = poolOff;
    qLocLen = totalLen;
  }
  return true;
}

// Parse quoted attribute value with entity expansion into TEXT_POOL
let parsedAttrValOff: i32 = 0;
let parsedAttrValLen: i32 = 0;

function parseAttrValue(): bool {
  if (pos >= xmlLen) return false;
  const quote = load<u8>(XML_BUF + <usize>pos);
  if (quote != 34 && quote != 39) return false;
  pos += 1;
  const valStart = textPtr;
  while (pos < xmlLen) {
    const c = load<u8>(XML_BUF + <usize>pos);
    if (c == quote) {
      pos += 1;
      parsedAttrValOff = valStart;
      parsedAttrValLen = textPtr - valStart;
      return true;
    }
    if (c == 38) {
      expandEntity();
    } else if (c == 13) {
      // XML 1.0 attribute whitespace normalization: CR/CRLF -> space
      pos += 1;
      if (pos < xmlLen && load<u8>(XML_BUF + <usize>pos) == 10) pos += 1;
      poolPushByte(32);
    } else if (c == 10 || c == 9) {
      pos += 1;
      poolPushByte(32);
    } else {
      poolPushByte(c);
      pos += 1;
    }
  }
  parseErrors += 1;
  parsedAttrValOff = valStart;
  parsedAttrValLen = textPtr - valStart;
  return false;
}

function parseComment(parent: i32, depth: i32): void {
  pos += 4; // skip "<!--"
  const start = pos;
  while (pos + 2 < xmlLen) {
    if (
      load<u8>(XML_BUF + <usize>pos) == 45 &&
      load<u8>(XML_BUF + <usize>(pos + 1)) == 45 &&
      load<u8>(XML_BUF + <usize>(pos + 2)) == 62
    ) {
      const len = pos - start;
      const off = poolAppendSlice(XML_BUF, start, len);
      const id = allocNode(NK_COMMENT, parent, depth);
      setNodeName(id, off, len, -1, 0, off, len);
      pos += 3;
      return;
    }
    pos += 1;
  }
  parseErrors += 1;
  pos = xmlLen;
}

function parseCdata(parent: i32, depth: i32): void {
  pos += 9; // skip "<![CDATA["
  const start = pos;
  while (pos + 2 < xmlLen) {
    if (
      load<u8>(XML_BUF + <usize>pos) == 93 &&
      load<u8>(XML_BUF + <usize>(pos + 1)) == 93 &&
      load<u8>(XML_BUF + <usize>(pos + 2)) == 62
    ) {
      const len = pos - start;
      const off = poolAppendSlice(XML_BUF, start, len);
      const id = allocNode(NK_CDATA, parent, depth);
      setNodeName(id, off, len, -1, 0, off, len);
      pos += 3;
      return;
    }
    pos += 1;
  }
  parseErrors += 1;
  pos = xmlLen;
}

function parsePI(parent: i32, depth: i32): void {
  pos += 2; // skip "<?"
  const tStart = pos;
  while (pos < xmlLen && isNameChar(<i32>load<u8>(XML_BUF + <usize>pos))) {
    pos += 1;
  }
  const tLen = pos - tStart;
  const isXmlDecl = sliceEqLit(XML_BUF, tStart, tLen, "xml");
  skipWs();
  const dStart = pos;
  while (pos + 1 < xmlLen) {
    if (load<u8>(XML_BUF + <usize>pos) == 63 && load<u8>(XML_BUF + <usize>(pos + 1)) == 62) {
      const dLen = pos - dStart;
      pos += 2;
      if (!isXmlDecl) {
        const targetOff = poolAppendSlice(XML_BUF, tStart, tLen);
        const dataOff = poolAppendSlice(XML_BUF, dStart, dLen);
        const id = allocNode(NK_PI, parent, depth);
        setNodeName(id, dataOff, dLen, -1, 0, targetOff, tLen);
      }
      return;
    }
    pos += 1;
  }
  parseErrors += 1;
  pos = xmlLen;
}

function skipDoctype(): void {
  pos += 9; // skip "<!DOCTYPE"
  let bracketDepth: i32 = 0;
  while (pos < xmlLen) {
    const c = load<u8>(XML_BUF + <usize>pos);
    pos += 1;
    if (c == 91) bracketDepth += 1;
    else if (c == 93 && bracketDepth > 0) bracketDepth -= 1;
    else if (c == 62 && bracketDepth == 0) return;
  }
}

export function getParseErrors(): i32 {
  return parseErrors;
}

export function getEntitiesExpanded(): i32 {
  return entitiesExpanded;
}

// Parse XML document from XML_BUF[0..xmlLen) into DOM arena. Returns document root node id (0).
export function parseXmlDocument(): i32 {
  pos = 0;
  parseErrors = 0;
  entitiesExpanded = 0;

  const docId = allocNode(NK_DOCUMENT, -1, 0);
  let curParent = docId;
  let curDepth: i32 = 1;

  while (pos < xmlLen) {
    const c = load<u8>(XML_BUF + <usize>pos);
    if (c == 60) {
      // Tag or markup construct
      if (matchLit("<!--")) {
        parseComment(curParent, curDepth);
      } else if (matchLit("<![CDATA[")) {
        parseCdata(curParent, curDepth);
      } else if (matchLit("<!DOCTYPE")) {
        skipDoctype();
      } else if (matchLit("<?")) {
        parsePI(curParent, curDepth);
      } else if (peek(1) == 47) {
        // Closing tag: </qname>
        pos += 2;
        const nameStart = pos;
        while (pos < xmlLen && isNameChar(<i32>load<u8>(XML_BUF + <usize>pos))) {
          pos += 1;
        }
        const nameLen = pos - nameStart;
        skipWs();
        if (pos < xmlLen && load<u8>(XML_BUF + <usize>pos) == 62) {
          pos += 1;
        } else {
          parseErrors += 1;
        }
        if (curParent <= 0) {
          parseErrors += 1;
        } else {
          if (!sliceEq(XML_BUF, nameStart, nameLen, TEXT_POOL, nodeNameOff(curParent), nodeNameLen(curParent))) {
            parseErrors += 1;
          }
          popNsBindingsAtDepth(nodeDepth(curParent));
          curParent = nodeParent(curParent);
          curDepth -= 1;
        }
      } else {
        // Start tag: <qname attr="val" ... [/]>
        pos += 1;
        if (!parseQName()) {
          parseErrors += 1;
          pos += 1;
          continue;
        }
        const elemFullOff = qFullOff;
        const elemFullLen = qFullLen;
        const elemPreOff = qPreOff;
        const elemPreLen = qPreLen;
        const elemLocOff = qLocOff;
        const elemLocLen = qLocLen;

        const elemId = allocNode(NK_ELEMENT, curParent, curDepth);
        setNodeName(elemId, elemFullOff, elemFullLen, elemPreOff, elemPreLen, elemLocOff, elemLocLen);

        let stagedCount: i32 = 0;
        let selfClosing = false;

        while (pos < xmlLen) {
          skipWs();
          const ch = peek(0);
          if (ch == 62) {
            pos += 1;
            break;
          }
          if (ch == 47 && peek(1) == 62) {
            selfClosing = true;
            pos += 2;
            break;
          }
          if (!parseQName()) {
            parseErrors += 1;
            pos += 1;
            break;
          }
          const aPreOff = qPreOff;
          const aPreLen = qPreLen;
          const aLocOff = qLocOff;
          const aLocLen = qLocLen;

          skipWs();
          if (peek(0) != 61) {
            parseErrors += 1;
            continue;
          }
          pos += 1;
          skipWs();
          if (!parseAttrValue()) {
            break;
          }

          // Check XML namespace declarations: xmlns="..." or xmlns:prefix="..."
          if (aPreLen == 0 && sliceEqLit(TEXT_POOL, aLocOff, aLocLen, "xmlns")) {
            pushNsBinding(-1, 0, parsedAttrValOff, parsedAttrValLen, curDepth);
          } else if (aPreLen == 5 && sliceEqLit(TEXT_POOL, aPreOff, aPreLen, "xmlns")) {
            pushNsBinding(aLocOff, aLocLen, parsedAttrValOff, parsedAttrValLen, curDepth);
          } else if (stagedCount < STAGED_ATTR_MAX) {
            const sp = STAGED_ATTR_MEM + <usize>(stagedCount * 24);
            store<i32>(sp + 0, aPreOff);
            store<i32>(sp + 4, aPreLen);
            store<i32>(sp + 8, aLocOff);
            store<i32>(sp + 12, aLocLen);
            store<i32>(sp + 16, parsedAttrValOff);
            store<i32>(sp + 20, parsedAttrValLen);
            stagedCount += 1;
          }
        }

        // Resolve element namespace (uses default xmlns if unprefixed)
        const elemNsIdx = lookupNsPrefix(TEXT_POOL, elemPreOff, elemPreLen);
        if (elemNsIdx >= 0) {
          const np = NS_MEM + <usize>(elemNsIdx * NS_STRIDE);
          setNodeNs(elemId, load<i32>(np + 8), load<i32>(np + 12));
        }

        // Resolve and commit staged attributes (unprefixed attributes do NOT inherit default xmlns!)
        for (let i: i32 = 0; i < stagedCount; i++) {
          const sp = STAGED_ATTR_MEM + <usize>(i * 24);
          const aPreOff = load<i32>(sp + 0);
          const aPreLen = load<i32>(sp + 4);
          const aLocOff = load<i32>(sp + 8);
          const aLocLen = load<i32>(sp + 12);
          const aValOff = load<i32>(sp + 16);
          const aValLen = load<i32>(sp + 20);
          let uOff: i32 = -1;
          let uLen: i32 = 0;
          if (aPreLen > 0) {
            const aNsIdx = lookupNsPrefix(TEXT_POOL, aPreOff, aPreLen);
            if (aNsIdx >= 0) {
              const np = NS_MEM + <usize>(aNsIdx * NS_STRIDE);
              uOff = load<i32>(np + 8);
              uLen = load<i32>(np + 12);
            }
          }
          allocAttr(elemId, aPreOff, aPreLen, aLocOff, aLocLen, uOff, uLen, aValOff, aValLen);
        }

        if (selfClosing) {
          popNsBindingsAtDepth(curDepth);
        } else {
          curParent = elemId;
          curDepth += 1;
        }
      }
    } else {
      // Character data until next '<'
      const tStart = textPtr;
      let hasNonWs = false;
      while (pos < xmlLen) {
        const ch = load<u8>(XML_BUF + <usize>pos);
        if (ch == 60) break;
        if (ch == 38) {
          expandEntity();
          hasNonWs = true;
        } else if (ch == 13) {
          pos += 1;
          if (pos < xmlLen && load<u8>(XML_BUF + <usize>pos) == 10) pos += 1;
          poolPushByte(10);
        } else {
          if (!isXmlSpace(<i32>ch)) hasNonWs = true;
          poolPushByte(ch);
          pos += 1;
        }
      }
      const tLen = textPtr - tStart;
      // Preserve significant text nodes inside elements
      if (tLen > 0 && (hasNonWs || curParent > 0)) {
        if (hasNonWs) {
          const tid = allocNode(NK_TEXT, curParent, curDepth);
          setNodeName(tid, tStart, tLen, -1, 0, tStart, tLen);
        }
      }
    }
  }

  return docId;
}
