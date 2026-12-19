import {
  VAL_BOOL,
  VAL_DOUBLE,
  VAL_DUR,
  VAL_ERR,
  VAL_INT,
  VAL_LIST,
  VAL_MAP,
  VAL_STR,
  VAL_TIME,
  listLen,
  mapLen,
  popIdx,
  pushVal,
  stkF64,
  stkI64,
  stkKind,
  stkRef,
  strPool,
} from "./types";

// Bounded backtracking regex matcher supporting ^, $, ., *, +, ?, [...], \d, \w
function matchCharClass(pat: string, pi: i32, ch: i32): i32 {
  // pat[pi] == '['; returns index after ']' or -1 on mismatch, negated if needed
  let idx = pi + 1;
  const n = pat.length;
  let negate = false;
  if (idx < n && pat.charCodeAt(idx) == 94) { // '^'
    negate = true;
    idx++;
  }
  let matched = false;
  while (idx < n && pat.charCodeAt(idx) != 93) { // ']'
    const c1 = pat.charCodeAt(idx);
    if (idx + 2 < n && pat.charCodeAt(idx + 1) == 45 && pat.charCodeAt(idx + 2) != 93) {
      const c2 = pat.charCodeAt(idx + 2);
      if (ch >= c1 && ch <= c2) matched = true;
      idx += 3;
    } else {
      if (ch == c1) matched = true;
      idx++;
    }
  }
  if (idx < n && pat.charCodeAt(idx) == 93) idx++;
  if (negate) matched = !matched;
  return matched ? idx : -1;
}

function matchAtom(pat: string, pi: i32, ch: i32): i32 {
  const pc = pat.charCodeAt(pi);
  if (pc == 46) return pi + 1; // '.'
  if (pc == 92 && pi + 1 < pat.length) { // '\'
    const esc = pat.charCodeAt(pi + 1);
    if (esc == 100) { // \d
      return (ch >= 48 && ch <= 57) ? pi + 2 : -1;
    }
    if (esc == 119) { // \w
      const ok = (ch >= 48 && ch <= 57) || (ch >= 65 && ch <= 90) || (ch >= 97 && ch <= 122) || ch == 95;
      return ok ? pi + 2 : -1;
    }
    return ch == esc ? pi + 2 : -1;
  }
  if (pc == 91) { // '['
    return matchCharClass(pat, pi, ch);
  }
  return ch == pc ? pi + 1 : -1;
}

function atomNextPos(pat: string, pi: i32): i32 {
  const pc = pat.charCodeAt(pi);
  if (pc == 92 && pi + 1 < pat.length) return pi + 2;
  if (pc == 91) {
    let j = pi + 1;
    while (j < pat.length && pat.charCodeAt(j) != 93) j++;
    return j < pat.length ? j + 1 : j;
  }
  return pi + 1;
}

function matchHere(pat: string, pi: i32, txt: string, ti: i32, budget: i32): bool {
  if (budget <= 0) return false;
  if (pi >= pat.length) return true;
  if (pat.charCodeAt(pi) == 36 && pi + 1 == pat.length) { // '$'
    return ti == txt.length;
  }

  const nextAtom = atomNextPos(pat, pi);
  const quant: i32 = nextAtom < pat.length ? pat.charCodeAt(nextAtom) : 0;

  if (quant == 42 || quant == 43 || quant == 63) { // '*', '+', '?'
    const afterQuant = nextAtom + 1;
    if (quant == 63) { // '?'
      if (ti < txt.length && matchAtom(pat, pi, txt.charCodeAt(ti)) >= 0) {
        if (matchHere(pat, afterQuant, txt, ti + 1, budget - 1)) return true;
      }
      return matchHere(pat, afterQuant, txt, ti, budget - 1);
    }
    let curTi = ti;
    if (quant == 43) { // '+' requires at least 1
      if (curTi >= txt.length || matchAtom(pat, pi, txt.charCodeAt(curTi)) < 0) return false;
      curTi++;
    }
    const startTi = curTi;
    while (curTi < txt.length && matchAtom(pat, pi, txt.charCodeAt(curTi)) >= 0) {
      curTi++;
    }
    while (curTi >= startTi) {
      if (matchHere(pat, afterQuant, txt, curTi, budget - 1)) return true;
      curTi--;
    }
    return false;
  }

  if (ti < txt.length && matchAtom(pat, pi, txt.charCodeAt(ti)) >= 0) {
    return matchHere(pat, nextAtom, txt, ti + 1, budget - 1);
  }
  return false;
}

export function celRegexMatches(txt: string, pat: string): bool {
  if (pat.length > 0 && pat.charCodeAt(0) == 94) { // '^'
    return matchHere(pat, 1, txt, 0, 256);
  }
  for (let i = 0; i <= txt.length; i++) {
    if (matchHere(pat, 0, txt, i, 256)) return true;
  }
  return false;
}

function parseIntDec(s: string, start: i32, end: i32): i64 {
  let acc: i64 = 0;
  for (let i = start; i < end; i++) {
    const c = s.charCodeAt(i);
    if (c < 48 || c > 57) return -1;
    acc = acc * 10 + i64(c - 48);
  }
  return acc;
}

export function parseDurationSec(s: string): i64 {
  const n = s.length;
  if (n < 2) return -1;
  const last = s.charCodeAt(n - 1);
  const num = parseIntDec(s, 0, n - 1);
  if (num < 0) return -1;
  if (last == 115) return num;         // 's'
  if (last == 109) return num * 60;    // 'm'
  if (last == 104) return num * 3600;  // 'h'
  return -1;
}

// Builtin handlers dispatched via funcref table (reference-types!)
export type BuiltinHandler = (argc: i32) => void;

function biMatches(argc: i32): void {
  if (argc != 2) { pushVal(VAL_ERR, 1, 0.0, 0); return; }
  const ip = popIdx();
  const is = popIdx();
  if (stkKind[is] != VAL_STR || stkKind[ip] != VAL_STR) {
    pushVal(VAL_ERR, 2, 0.0, 0);
    return;
  }
  const ok = celRegexMatches(strPool[stkRef[is]], strPool[stkRef[ip]]);
  pushVal(VAL_BOOL, ok ? 1 : 0, 0.0, 0);
}

function biStartsWith(argc: i32): void {
  if (argc != 2) { pushVal(VAL_ERR, 1, 0.0, 0); return; }
  const ip = popIdx();
  const is = popIdx();
  if (stkKind[is] != VAL_STR || stkKind[ip] != VAL_STR) {
    pushVal(VAL_ERR, 2, 0.0, 0);
    return;
  }
  const ok = strPool[stkRef[is]].startsWith(strPool[stkRef[ip]]);
  pushVal(VAL_BOOL, ok ? 1 : 0, 0.0, 0);
}

function biEndsWith(argc: i32): void {
  if (argc != 2) { pushVal(VAL_ERR, 1, 0.0, 0); return; }
  const ip = popIdx();
  const is = popIdx();
  if (stkKind[is] != VAL_STR || stkKind[ip] != VAL_STR) {
    pushVal(VAL_ERR, 2, 0.0, 0);
    return;
  }
  const ok = strPool[stkRef[is]].endsWith(strPool[stkRef[ip]]);
  pushVal(VAL_BOOL, ok ? 1 : 0, 0.0, 0);
}

function biContains(argc: i32): void {
  if (argc != 2) { pushVal(VAL_ERR, 1, 0.0, 0); return; }
  const ip = popIdx();
  const is = popIdx();
  if (stkKind[is] != VAL_STR || stkKind[ip] != VAL_STR) {
    pushVal(VAL_ERR, 2, 0.0, 0);
    return;
  }
  const ok = strPool[stkRef[is]].includes(strPool[stkRef[ip]]);
  pushVal(VAL_BOOL, ok ? 1 : 0, 0.0, 0);
}

function biSize(argc: i32): void {
  if (argc != 1) { pushVal(VAL_ERR, 1, 0.0, 0); return; }
  const ia = popIdx();
  const k = stkKind[ia];
  if (k == VAL_STR) {
    pushVal(VAL_INT, i64(strPool[stkRef[ia]].length), 0.0, 0);
  } else if (k == VAL_LIST) {
    pushVal(VAL_INT, i64(listLen[stkRef[ia]]), 0.0, 0);
  } else if (k == VAL_MAP) {
    pushVal(VAL_INT, i64(mapLen[stkRef[ia]]), 0.0, 0);
  } else {
    pushVal(VAL_ERR, 3, 0.0, 0);
  }
}

// Uses saturating-float-to-int (i32.trunc_sat_f64_s / i64.trunc_sat_f64_s)
function biToInt(argc: i32): void {
  if (argc != 1) { pushVal(VAL_ERR, 1, 0.0, 0); return; }
  const ia = popIdx();
  const k = stkKind[ia];
  if (k == VAL_INT) {
    pushVal(VAL_INT, stkI64[ia], 0.0, 0);
  } else if (k == VAL_DOUBLE) {
    // Explicit saturating float-to-int truncation
    const sat32: i32 = i32(stkF64[ia]);
    pushVal(VAL_INT, i64(sat32), 0.0, 0);
  } else if (k == VAL_TIME || k == VAL_DUR) {
    pushVal(VAL_INT, stkI64[ia], 0.0, 0);
  } else {
    pushVal(VAL_ERR, 4, 0.0, 0);
  }
}

function biDuration(argc: i32): void {
  if (argc != 1) { pushVal(VAL_ERR, 1, 0.0, 0); return; }
  const ia = popIdx();
  if (stkKind[ia] != VAL_STR) { pushVal(VAL_ERR, 5, 0.0, 0); return; }
  const d = parseDurationSec(strPool[stkRef[ia]]);
  if (d < 0) { pushVal(VAL_ERR, 6, 0.0, 0); return; }
  pushVal(VAL_DUR, d, 0.0, 0);
}

function biTimestamp(argc: i32): void {
  if (argc != 1) { pushVal(VAL_ERR, 1, 0.0, 0); return; }
  const ia = popIdx();
  if (stkKind[ia] == VAL_INT) {
    pushVal(VAL_TIME, stkI64[ia], 0.0, 0);
  } else if (stkKind[ia] == VAL_DOUBLE) {
    const t32: i32 = i32(stkF64[ia]);
    pushVal(VAL_TIME, i64(t32), 0.0, 0);
  } else {
    pushVal(VAL_ERR, 7, 0.0, 0);
  }
}

export const BI_MATCHES: i32 = 0;
export const BI_STARTS_WITH: i32 = 1;
export const BI_ENDS_WITH: i32 = 2;
export const BI_CONTAINS: i32 = 3;
export const BI_SIZE: i32 = 4;
export const BI_TO_INT: i32 = 5;
export const BI_DURATION: i32 = 6;
export const BI_TIMESTAMP: i32 = 7;

const BUILTIN_TABLE: StaticArray<BuiltinHandler> = [
  biMatches,
  biStartsWith,
  biEndsWith,
  biContains,
  biSize,
  biToInt,
  biDuration,
  biTimestamp,
];

export function dispatchBuiltin(id: i32, argc: i32): void {
  if (id < 0 || id >= BUILTIN_TABLE.length) {
    pushVal(VAL_ERR, 99, 0.0, 0);
    return;
  }
  const fn = BUILTIN_TABLE[id];
  fn(argc);
}
