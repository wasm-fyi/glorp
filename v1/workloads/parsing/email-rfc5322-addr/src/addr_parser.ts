import {
  TOK_AT,
  TOK_ATOM,
  TOK_COLON,
  TOK_COMMA,
  TOK_DLITERAL,
  TOK_DOT,
  TOK_EOF,
  TOK_LANGLE,
  TOK_QSTRING,
  TOK_RANGLE,
  TOK_SEMI,
  arenaWriteByte,
  gArenaLen,
  gTokCount,
  srcBufPtr,
  strArenaPtr,
  tokKind,
  tokLen,
  tokOff,
  tokenizeAddrRange,
} from "./cfws_lexer";

export const MAX_MAILBOXES: i32 = 128;
export const MAX_GROUPS: i32 = 32;

// Mailbox record (28 bytes):
//  +0: dispOff (u32), +4: dispLen (u32)
//  +8: localOff (u32), +12: localLen (u32)
// +16: domOff (u32), +20: domLen (u32)
// +24: groupIdx (i32, -1 if top-level mailbox)
const mboxBufPtr: usize = memory.data(128 * 28);
// Group record (12 bytes): nameOff (u32), nameLen (u32), memberCount (u32)
const groupBufPtr: usize = memory.data(32 * 12);

export let gMboxCount: i32 = 0;
export let gGroupCount: i32 = 0;
let tokPos: i32 = 0;

export function resetParsedAddrs(): void {
  gMboxCount = 0;
  gGroupCount = 0;
}

function recordMailbox(
  dispOff: u32,
  dispLen: u32,
  localOff: u32,
  localLen: u32,
  domOff: u32,
  domLen: u32,
  groupIdx: i32
): bool {
  if (gMboxCount >= MAX_MAILBOXES) return false;
  const p = mboxBufPtr + <usize>(gMboxCount * 28);
  store<u32>(p, dispOff);
  store<u32>(p + 4, dispLen);
  store<u32>(p + 8, localOff);
  store<u32>(p + 12, localLen);
  store<u32>(p + 16, domOff);
  store<u32>(p + 20, domLen);
  store<i32>(p + 24, groupIdx);
  gMboxCount += 1;
  return true;
}

function recordGroup(nameOff: u32, nameLen: u32): i32 {
  if (gGroupCount >= MAX_GROUPS) return -1;
  const idx = gGroupCount;
  const p = groupBufPtr + <usize>(idx * 12);
  store<u32>(p, nameOff);
  store<u32>(p + 4, nameLen);
  store<u32>(p + 8, 0);
  gGroupCount += 1;
  return idx;
}

function incGroupMembers(gIdx: i32): void {
  if (gIdx < 0) return;
  const p = groupBufPtr + <usize>(gIdx * 12 + 8);
  store<u32>(p, load<u32>(p) + 1);
}

function copyArenaSlice(off: u32, len: u32): bool {
  for (let i: u32 = 0; i < len; i++) {
    if (!arenaWriteByte(load<u8>(strArenaPtr + <usize>(off + i)))) return false;
  }
  return true;
}

// Parse local-part = dot-atom / quoted-string / obs-local-part (word *( "." word ))
function parseLocalPart(): u64 {
  const outStart = <u32>gArenaLen;
  const k0 = tokKind(tokPos);
  if (k0 != TOK_ATOM && k0 != TOK_QSTRING) return 0;
  if (k0 == TOK_QSTRING) {
    // Preserve quotes or store unescaped? Store unescaped local-part
    if (!copyArenaSlice(tokOff(tokPos), tokLen(tokPos))) return 0;
  } else {
    if (!copyArenaSlice(tokOff(tokPos), tokLen(tokPos))) return 0;
  }
  tokPos += 1;

  while (tokKind(tokPos) == TOK_DOT) {
    tokPos += 1;
    const kn = tokKind(tokPos);
    if (kn != TOK_ATOM && kn != TOK_QSTRING) return 0; // trailing or consecutive dot forbidden!
    if (!arenaWriteByte(0x2E)) return 0; // '.'
    if (!copyArenaSlice(tokOff(tokPos), tokLen(tokPos))) return 0;
    tokPos += 1;
  }

  const outLen = <u32>gArenaLen - outStart;
  return (<u64>outStart << 32) | <u64>outLen | (1 << 63);
}

// Parse domain = dot-atom / domain-literal
function parseDomain(): u64 {
  const k0 = tokKind(tokPos);
  if (k0 == TOK_DLITERAL) {
    const off = tokOff(tokPos);
    const len = tokLen(tokPos);
    tokPos += 1;
    return (<u64>off << 32) | <u64>len | (1 << 63);
  }
  if (k0 != TOK_ATOM) return 0;

  const outStart = <u32>gArenaLen;
  if (!copyArenaSlice(tokOff(tokPos), tokLen(tokPos))) return 0;
  tokPos += 1;

  while (tokKind(tokPos) == TOK_DOT) {
    tokPos += 1;
    if (tokKind(tokPos) != TOK_ATOM) return 0;
    if (!arenaWriteByte(0x2E)) return 0;
    if (!copyArenaSlice(tokOff(tokPos), tokLen(tokPos))) return 0;
    tokPos += 1;
  }

  const outLen = <u32>gArenaLen - outStart;
  return (<u64>outStart << 32) | <u64>outLen | (1 << 63);
}

function parseAddrSpec(dispOff: u32, dispLen: u32, groupIdx: i32): bool {
  const lp = parseLocalPart();
  if (lp == 0) return false;
  if (tokKind(tokPos) != TOK_AT) return false;
  tokPos += 1;
  const dm = parseDomain();
  if (dm == 0) return false;

  const localOff = <u32>((lp >> 32) & 0x7FFFFFFF);
  const localLen = <u32>(lp & 0xFFFFFFFF);
  const domOff = <u32>((dm >> 32) & 0x7FFFFFFF);
  const domLen = <u32>(dm & 0xFFFFFFFF);
  if (!recordMailbox(dispOff, dispLen, localOff, localLen, domOff, domLen, groupIdx)) return false;
  incGroupMembers(groupIdx);
  return true;
}

// Parse phrase = 1*word (ATOM | QSTRING)
function parsePhrase(): u64 {
  const outStart = <u32>gArenaLen;
  let cnt: i32 = 0;
  while (tokKind(tokPos) == TOK_ATOM || tokKind(tokPos) == TOK_QSTRING) {
    if (cnt > 0) {
      if (!arenaWriteByte(0x20)) return 0;
    }
    if (!copyArenaSlice(tokOff(tokPos), tokLen(tokPos))) return 0;
    tokPos += 1;
    cnt += 1;
  }
  if (cnt == 0) return 0;
  const outLen = <u32>gArenaLen - outStart;
  return (<u64>outStart << 32) | <u64>outLen | (1 << 63);
}

// Parse mailbox = name-addr / addr-spec
function parseMailbox(groupIdx: i32): bool {
  const k0 = tokKind(tokPos);
  if (k0 == TOK_LANGLE) {
    tokPos += 1;
    if (!parseAddrSpec(0, 0, groupIdx)) return false;
    if (tokKind(tokPos) != TOK_RANGLE) return false;
    tokPos += 1;
    return true;
  }

  // Lookahead to distinguish `display-name <addr-spec>` vs bare `addr-spec`
  const saved = tokPos;
  const savedArena = gArenaLen;
  // Scan ahead for '<' before ',', ';', ':', or EOF
  let scan = tokPos;
  let sawLangle = false;
  while (scan < gTokCount) {
    const sk = tokKind(scan);
    if (sk == TOK_LANGLE) { sawLangle = true; break; }
    if (sk == TOK_COMMA || sk == TOK_SEMI || sk == TOK_COLON || sk == TOK_EOF) break;
    scan += 1;
  }

  if (sawLangle) {
    const phr = parsePhrase();
    if (phr == 0) return false;
    if (tokKind(tokPos) != TOK_LANGLE) return false;
    tokPos += 1;
    const dispOff = <u32>((phr >> 32) & 0x7FFFFFFF);
    const dispLen = <u32>(phr & 0xFFFFFFFF);
    if (!parseAddrSpec(dispOff, dispLen, groupIdx)) return false;
    if (tokKind(tokPos) != TOK_RANGLE) return false;
    tokPos += 1;
    return true;
  }

  tokPos = saved;
  return parseAddrSpec(0, 0, groupIdx) && (savedArena >= 0);
}

function parseAddress(): bool {
  // Check for group: phrase ":" [mailbox *("," mailbox)] ";"
  const saved = tokPos;
  let scan = tokPos;
  let sawColon = false;
  while (scan < gTokCount) {
    const sk = tokKind(scan);
    if (sk == TOK_COLON) { sawColon = true; break; }
    if (sk == TOK_LANGLE || sk == TOK_AT || sk == TOK_COMMA || sk == TOK_SEMI || sk == TOK_EOF) break;
    scan += 1;
  }

  if (sawColon) {
    const grpName = parsePhrase();
    if (grpName == 0) return false;
    if (tokKind(tokPos) != TOK_COLON) return false;
    tokPos += 1;

    const gOff = <u32>((grpName >> 32) & 0x7FFFFFFF);
    const gLen = <u32>(grpName & 0xFFFFFFFF);
    const gIdx = recordGroup(gOff, gLen);
    if (gIdx < 0) return false;

    if (tokKind(tokPos) != TOK_SEMI) {
      while (true) {
        if (tokKind(tokPos) == TOK_COMMA) {
          // obs-mbox-list allows empty list items
          tokPos += 1;
          continue;
        }
        if (!parseMailbox(gIdx)) return false;
        if (tokKind(tokPos) == TOK_COMMA) {
          tokPos += 1;
          if (tokKind(tokPos) == TOK_SEMI) break;
          continue;
        }
        break;
      }
    }
    if (tokKind(tokPos) != TOK_SEMI) return false;
    tokPos += 1;
    return true;
  }

  tokPos = saved;
  return parseMailbox(-1);
}

export function parseAddressListRange(start: i32, limit: i32): bool {
  if (!tokenizeAddrRange(start, limit)) return false;
  tokPos = 0;
  if (tokKind(0) == TOK_EOF) return false;

  while (true) {
    if (!parseAddress()) return false;
    if (tokKind(tokPos) == TOK_COMMA) {
      tokPos += 1;
      if (tokKind(tokPos) == TOK_EOF) break; // trailing comma tolerance or fail? RFC 5322 obs-addr-list allows trailing ','
      continue;
    }
    break;
  }

  return tokKind(tokPos) == TOK_EOF;
}

function asciiLower(b: u8): u8 {
  return (b >= 0x41 && b <= 0x5A) ? b + 32 : b;
}

function isAddressHeader(nameStart: i32, nameLen: i32): bool {
  const targets: StaticArray<string> = ["from", "to", "cc", "bcc", "reply-to", "sender"];
  for (let t: i32 = 0; t < targets.length; t++) {
    const lit = targets[t];
    if (lit.length != nameLen) continue;
    let ok = true;
    for (let i: i32 = 0; i < nameLen; i++) {
      if (asciiLower(load<u8>(srcBufPtr + <usize>(nameStart + i))) != <u8>lit.charCodeAt(i)) {
        ok = false;
        break;
      }
    }
    if (ok) return true;
  }
  return false;
}

// Parse unfolded RFC 5322 header lines (`Name: Value\n`)
export function parseMessageHeaders(totalLen: i32): i32 {
  let pos: i32 = 0;
  let addrHeadersParsed: i32 = 0;
  while (pos < totalLen) {
    let lineEnd = pos;
    while (lineEnd < totalLen && load<u8>(srcBufPtr + <usize>lineEnd) != 0x0A) {
      lineEnd += 1;
    }
    let trimmedEnd = lineEnd;
    if (trimmedEnd > pos && load<u8>(srcBufPtr + <usize>(trimmedEnd - 1)) == 0x0D) {
      trimmedEnd -= 1;
    }
    if (trimmedEnd == pos) {
      break; // blank line terminates headers
    }
    let colon: i32 = -1;
    for (let i: i32 = pos; i < trimmedEnd; i++) {
      if (load<u8>(srcBufPtr + <usize>i) == 0x3A) {
        colon = i;
        break;
      }
    }
    if (colon <= pos) return -1;
    if (isAddressHeader(pos, colon - pos)) {
      if (!parseAddressListRange(colon + 1, trimmedEnd)) return -1;
      addrHeadersParsed += 1;
    }
    pos = lineEnd + 1;
  }
  return addrHeadersParsed;
}

export function hashParsedResults(hIn: u64): u64 {
  let h = hIn;
  h = ((h ^ <u64>gMboxCount) * 1099511628211) ^ (<u64>gGroupCount << 16);
  for (let i: i32 = 0; i < gMboxCount; i++) {
    const p = mboxBufPtr + <usize>(i * 28);
    const dOff = load<u32>(p);
    const dLen = load<u32>(p + 4);
    const lOff = load<u32>(p + 8);
    const lLen = load<u32>(p + 12);
    const domOff = load<u32>(p + 16);
    const domLen = load<u32>(p + 20);
    const gIdx = load<i32>(p + 24);
    h = (h ^ <u64>(gIdx + 10)) * 1099511628211;
    for (let k: u32 = 0; k < dLen; k++) {
      h = (h ^ <u64>load<u8>(strArenaPtr + <usize>(dOff + k))) * 1099511628211;
    }
    h = (h ^ 0xFF) * 1099511628211;
    for (let k: u32 = 0; k < lLen; k++) {
      h = (h ^ <u64>load<u8>(strArenaPtr + <usize>(lOff + k))) * 1099511628211;
    }
    h = (h ^ 0x40) * 1099511628211;
    for (let k: u32 = 0; k < domLen; k++) {
      h = (h ^ <u64>load<u8>(strArenaPtr + <usize>(domOff + k))) * 1099511628211;
    }
  }
  for (let g: i32 = 0; g < gGroupCount; g++) {
    const gp = groupBufPtr + <usize>(g * 12);
    const nOff = load<u32>(gp);
    const nLen = load<u32>(gp + 4);
    const mCnt = load<u32>(gp + 8);
    h = (h ^ <u64>mCnt) * 1099511628211;
    for (let k: u32 = 0; k < nLen; k++) {
      h = (h ^ <u64>load<u8>(strArenaPtr + <usize>(nOff + k))) * 1099511628211;
    }
  }
  return h;
}
