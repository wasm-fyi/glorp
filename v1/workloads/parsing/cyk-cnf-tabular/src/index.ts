import "./abort";
import { loadArithCnf, loadBoolCnf, loadDyck2Cnf } from "./grammar";
import {
  cykChartMask,
  cykRun,
  cykTreeCount,
  inputPtr,
  verifyReconstructedTree,
} from "./cyk";

function mix64(h: u64, v: u64): u64 {
  let x = (h ^ v) * 1099511628211;
  return x ^ (x >> 31);
}

function setArithInput(s: string): i32 {
  const n = s.length;
  for (let i: i32 = 0; i < n; i++) {
    const ch = s.charCodeAt(i);
    let code: u8 = 0;
    if (ch == 0x78) code = 1; // 'x'
    else if (ch == 0x2b) code = 2; // '+'
    else if (ch == 0x2a) code = 3; // '*'
    else if (ch == 0x28) code = 4; // '('
    else if (ch == 0x29) code = 5; // ')'
    store<u8>(inputPtr + <usize>i, code);
  }
  return n;
}

function setDyckInput(s: string): i32 {
  const n = s.length;
  for (let i: i32 = 0; i < n; i++) {
    const ch = s.charCodeAt(i);
    let code: u8 = 0;
    if (ch == 0x28) code = 1; // '('
    else if (ch == 0x29) code = 2; // ')'
    else if (ch == 0x5b) code = 3; // '['
    else if (ch == 0x5d) code = 4; // ']'
    store<u8>(inputPtr + <usize>i, code);
  }
  return n;
}

function setBoolInput(s: string): i32 {
  const n = s.length;
  for (let i: i32 = 0; i < n; i++) {
    const ch = s.charCodeAt(i);
    let code: u8 = 0;
    if (ch == 0x54) code = 1; // 'T'
    else if (ch == 0x46) code = 2; // 'F'
    else if (ch == 0x26) code = 3; // '&'
    else if (ch == 0x7c) code = 4; // '|'
    else if (ch == 0x21) code = 5; // '!'
    else if (ch == 0x28) code = 6; // '('
    else if (ch == 0x29) code = 7; // ')'
    store<u8>(inputPtr + <usize>i, code);
  }
  return n;
}

export function benchmark(): u64 {
  let h: u64 = 14695981039346656037;

  // 1. Arithmetic CNF grammar + Catalan ambiguity checks
  loadArithCnf();
  const arithValid: StaticArray<string> = [
    "x",
    "x+x",
    "x+x*x",
    "x+x+x+x",          // C_3 = 5 parse trees
    "x+x+x+x+x",        // C_4 = 14 parse trees
    "x+x+x+x+x+x",      // C_5 = 42 parse trees
    "(x+x)*(x+x*x)",
    "((x+x*x)+(x*(x+x)))*x+(x+x)",
    "x+x*x+x*x+x*x+x*x+x*x+x*x",
  ];
  const expectedCounts: StaticArray<u64> = [1, 1, 2, 5, 14, 42, 2, 4, 208012];

  for (let i: i32 = 0; i < arithValid.length; i++) {
    const n = setArithInput(arithValid[i]);
    if (!cykRun(n)) return 0xDEAD0001 + <u64>i;
    const cnt = cykTreeCount(n);
    if (cnt != expectedCounts[i]) return 0xDEAD0020 + <u64>i;
    const treeHash = verifyReconstructedTree(n);
    if (treeHash == 0) return 0xDEAD0040 + <u64>i;
    h = mix64(h, cnt ^ treeHash ^ <u64>cykChartMask(0, n));
  }

  const arithInvalid: StaticArray<string> = [
    "+x",
    "x++x",
    "(x+x",
    "x+x)",
    "()",
    "x*(+x)",
  ];
  for (let i: i32 = 0; i < arithInvalid.length; i++) {
    const n = setArithInput(arithInvalid[i]);
    if (cykRun(n)) return 0xDEAD0060 + <u64>i;
    h = mix64(h, <u64>cykChartMask(0, n) ^ <u64>(i + 17));
  }

  // 2. Dyck-2 balanced brackets CNF
  loadDyck2Cnf();
  const dyckValid: StaticArray<string> = [
    "()",
    "([])",
    "()[]()[]",
    "([()[]]([])())",
    "(([[()()]])[()[]])([]())",
    "[[()]([])[[()]()]](()()[[]])",
  ];
  for (let i: i32 = 0; i < dyckValid.length; i++) {
    const n = setDyckInput(dyckValid[i]);
    if (!cykRun(n)) return 0xDEAD0100 + <u64>i;
    const cnt = cykTreeCount(n);
    const treeHash = verifyReconstructedTree(n);
    if (treeHash == 0) return 0xDEAD0120 + <u64>i;
    h = mix64(h, cnt ^ treeHash);
  }

  const dyckInvalid: StaticArray<string> = [
    "(",
    "([)]",
    "(()]",
    "[]][",
    "((())",
  ];
  for (let i: i32 = 0; i < dyckInvalid.length; i++) {
    const n = setDyckInput(dyckInvalid[i]);
    if (cykRun(n)) return 0xDEAD0140 + <u64>i;
    h = mix64(h, <u64>cykChartMask(0, n) ^ <u64>(i + 91));
  }

  // 3. Boolean formula CNF
  loadBoolCnf();
  const boolValid: StaticArray<string> = [
    "!T",
    "T&F|!T",
    "!(T|F)&(!F|T)",
    "((T&!F)|(F&!T))&!(T&F)|!(!T)",
  ];
  for (let i: i32 = 0; i < boolValid.length; i++) {
    const n = setBoolInput(boolValid[i]);
    if (!cykRun(n)) return 0xDEAD0200 + <u64>i;
    const cnt = cykTreeCount(n);
    const treeHash = verifyReconstructedTree(n);
    if (treeHash == 0) return 0xDEAD0220 + <u64>i;
    h = mix64(h, cnt ^ treeHash);
  }

  const boolInvalid: StaticArray<string> = [
    "T!",
    "T&&F",
    "(T|F",
    "!()",
  ];
  for (let i: i32 = 0; i < boolInvalid.length; i++) {
    const n = setBoolInput(boolInvalid[i]);
    if (cykRun(n)) return 0xDEAD0240 + <u64>i;
    h = mix64(h, <u64>cykChartMask(0, n) ^ <u64>(i + 203));
  }

  return h;
}
