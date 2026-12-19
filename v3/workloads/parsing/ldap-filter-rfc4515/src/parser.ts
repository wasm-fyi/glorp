@external("filter_gc", "flt_reset")
export declare function flt_reset(): void;

@external("filter_gc", "flt_new_comp")
declare function flt_new_comp(kind: i32, nc: i32): i32;

@external("filter_gc", "flt_comp_set")
declare function flt_comp_set(comp_idx: i32, slot: i32, child_idx: i32): void;

@external("filter_gc", "flt_new_not")
declare function flt_new_not(inner: i32): i32;

@external("filter_gc", "flt_new_present")
declare function flt_new_present(ah: i32): i32;

@external("filter_gc", "flt_new_simple")
declare function flt_new_simple(op: i32, ah: i32, vh: i32, vlen: i32): i32;

@external("filter_gc", "flt_new_substr")
declare function flt_new_substr(ah: i32, hi: i32, hf: i32, na: i32, ph: i32): i32;

@external("filter_gc", "flt_new_ext")
declare function flt_new_ext(ah: i32, dn: i32, rh: i32, vh: i32): i32;

@external("filter_gc", "flt_hash")
export declare function flt_hash(idx: i32): u64;

@external("filter_gc", "flt_count")
export declare function flt_count(): i32;

const srcBuf: usize = memory.data(4096);
const childScratch: usize = memory.data(32 * 4 * 16);

let srcLen: i32 = 0;
let pos: i32 = 0;
let depth: i32 = 0;
export let parseErrors: i32 = 0;
export let hexEscapesDecoded: i32 = 0;
export let substrFilters: i32 = 0;
export let approxFilters: i32 = 0;
export let extFilters: i32 = 0;

@inline
function peek(): i32 {
  if (pos >= srcLen) return -1;
  return <i32>load<u8>(srcBuf + <usize>pos);
}

@inline
function hexDigit(c: i32): i32 {
  if (c >= 48 && c <= 57) return c - 48;
  if (c >= 97 && c <= 102) return 10 + (c - 97);
  if (c >= 65 && c <= 70) return 10 + (c - 65);
  return -1;
}

@inline
function toLower(c: i32): i32 {
  return (c >= 65 && c <= 90) ? c + 32 : c;
}

function parseAssertionValue(allowWildcard: bool): i32 {
  // Returns packed (val_hash) while updating module counters; sets out variables via globals
  let h: i32 = <i32>0x811c9dc5;
  let decodedLen: i32 = 0;
  let starCount: i32 = 0;
  let hasInit: i32 = 0;
  let hasFinal: i32 = 0;
  let curPartLen: i32 = 0;

  while (pos < srcLen) {
    const c = peek();
    if (c == 41) break; // ')'
    if (c == 40) {
      // Unescaped '(' is illegal in RFC 4515 assertionvalue
      parseErrors++;
      break;
    }
    if (c == 42) {
      // '*'
      if (!allowWildcard) {
        parseErrors++;
      }
      if (starCount == 0 && curPartLen > 0) hasInit = 1;
      starCount++;
      curPartLen = 0;
      h = (h ^ 0x2A00) * 16777619;
      pos++;
      continue;
    }
    if (c == 92) {
      // '\' + 2 hex digits (RFC 4515 Section 4)
      pos++;
      if (pos + 1 >= srcLen) {
        parseErrors++;
        break;
      }
      const d1 = hexDigit(<i32>load<u8>(srcBuf + <usize>pos));
      const d2 = hexDigit(<i32>load<u8>(srcBuf + <usize>(pos + 1)));
      if (d1 < 0 || d2 < 0) {
        parseErrors++;
        break;
      }
      pos += 2;
      const b = (d1 << 4) | d2;
      hexEscapesDecoded++;
      h = (h ^ b) * 16777619;
      decodedLen++;
      curPartLen++;
      continue;
    }
    pos++;
    h = (h ^ c) * 16777619;
    decodedLen++;
    curPartLen++;
  }
  if (starCount > 0 && curPartLen > 0) hasFinal = 1;

  lastValHash = h;
  lastValLen = decodedLen;
  lastStars = starCount;
  lastHasInit = hasInit;
  lastHasFinal = hasFinal;
  return h;
}

let lastValHash: i32 = 0;
let lastValLen: i32 = 0;
let lastStars: i32 = 0;
let lastHasInit: i32 = 0;
let lastHasFinal: i32 = 0;

function parseFilter(): i32 {
  if (peek() != 40) {
    parseErrors++;
    return flt_new_present(0);
  }
  pos++; // '('
  const c = peek();
  if (c == 38 || c == 124) {
    // '&' or '|'
    const kind: i32 = (c == 38) ? 0 : 1;
    pos++;
    const slotBase = childScratch + <usize>(depth * 32 * 4);
    depth++;
    let nc: i32 = 0;
    while (peek() == 40) {
      const child = parseFilter();
      if (nc < 32) {
        store<i32>(slotBase + <usize>(nc << 2), child);
        nc++;
      }
    }
    depth--;
    if (nc == 0) parseErrors++;
    if (peek() == 41) pos++;
    else parseErrors++;
    const compIdx = flt_new_comp(kind, nc);
    for (let i: i32 = 0; i < nc; i++) {
      flt_comp_set(compIdx, i, load<i32>(slotBase + <usize>(i << 2)));
    }
    return compIdx;
  }
  if (c == 33) {
    // '!'
    pos++;
    const inner = parseFilter();
    if (peek() == 41) pos++;
    else parseErrors++;
    return flt_new_not(inner);
  }

  // Item: attr [= | ~= | >= | <= | :dn:oid:=] assertionvalue
  let attrHash: i32 = <i32>0x811c9dc5;
  let attrLen: i32 = 0;
  let dnFlag: i32 = 0;
  let ruleHash: i32 = 0;
  let isExt: bool = false;

  while (pos < srcLen) {
    const ch = peek();
    if (ch == 61 || ch == 126 || ch == 62 || ch == 60 || ch == 58 || ch == 41) break;
    attrHash = (attrHash ^ toLower(ch)) * 16777619;
    attrLen++;
    pos++;
  }

  if (peek() == 58) {
    // Extensible match: [":dn"] [":" matchingrule] ":="
    isExt = true;
    extFilters++;
    while (peek() == 58) {
      pos++;
      if (peek() == 61) {
        pos++;
        break;
      }
      // Read ":dn" or ":oid"
      const segStart = pos;
      let segH: i32 = <i32>0x811c9dc5;
      while (pos < srcLen && peek() != 58 && peek() != 41) {
        segH = (segH ^ toLower(peek())) * 16777619;
        pos++;
      }
      if (pos - segStart == 2 &&
          toLower(<i32>load<u8>(srcBuf + <usize>segStart)) == 100 &&
          toLower(<i32>load<u8>(srcBuf + <usize>(segStart + 1))) == 110) {
        dnFlag = 1;
      } else {
        ruleHash = segH;
      }
    }
    if (attrLen == 0 && ruleHash == 0) parseErrors++;
    const vh = parseAssertionValue(false);
    if (peek() == 41) pos++;
    else parseErrors++;
    return flt_new_ext(attrHash, dnFlag, ruleHash, vh);
  }

  let cmpOp: i32 = -1; // 0: =, 1: ~=, 2: >=, 3: <=
  const op1 = peek();
  if (op1 == 61) {
    cmpOp = 0;
    pos++;
  } else if (op1 == 126 || op1 == 62 || op1 == 60) {
    cmpOp = (op1 == 126) ? 1 : ((op1 == 62) ? 2 : 3);
    pos++;
    if (peek() == 61) pos++;
    else parseErrors++;
    if (cmpOp == 1) approxFilters++;
  } else {
    parseErrors++;
  }

  const vh = parseAssertionValue(cmpOp == 0);
  if (peek() == 41) pos++;
  else parseErrors++;

  if (cmpOp == 0 && lastStars == 1 && lastValLen == 0) {
    // Present filter `attr=*`
    return flt_new_present(attrHash);
  }
  if (cmpOp == 0 && lastStars > 0) {
    substrFilters++;
    const nAny = lastStars - 1;
    return flt_new_substr(attrHash, lastHasInit, lastHasFinal, nAny, vh);
  }
  return flt_new_simple(cmpOp, attrHash, vh, lastValLen);
}

export function parseLdapFilter(filter: string): i32 {
  srcLen = filter.length;
  if (srcLen > 4095) srcLen = 4095;
  for (let i: i32 = 0; i < srcLen; i++) {
    store<u8>(srcBuf + <usize>i, <u8>(filter.charCodeAt(i) & 0xFF));
  }
  pos = 0;
  depth = 0;
  parseErrors = 0;
  const root = parseFilter();
  if (pos != srcLen) parseErrors++;
  return root;
}
