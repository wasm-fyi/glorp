export const MAX_NTS: i32 = 32;
export const MAX_TERMS: i32 = 64;
export const MAX_BIN_RULES: i32 = 128;

// Static grammar storage (zero dynamic allocations)
const termMaskPtr: usize = memory.data(64 * 4);       // u32[64]
const binLhsPtr: usize = memory.data(128);            // u8[128]
const binRhs1Ptr: usize = memory.data(128);           // u8[128]
const binRhs2Ptr: usize = memory.data(128);           // u8[128]
// Indexed adjacency by pair (b, c) -> u32 bitmask of lhs A such that A -> B C
// 32 * 32 * 4 = 4096 bytes for O(1) pair-to-lhs lookup!
const pairMaskPtr: usize = memory.data(32 * 32 * 4);

let gNumNts: i32 = 0;
let gStartNt: i32 = 0;
let gBinCount: i32 = 0;

export function grammarReset(numNts: i32, startNt: i32): void {
  gNumNts = numNts;
  gStartNt = startNt;
  gBinCount = 0;
  for (let i: i32 = 0; i < MAX_TERMS; i++) {
    store<u32>(termMaskPtr + <usize>(i << 2), 0);
  }
  for (let i: i32 = 0; i < 32 * 32; i++) {
    store<u32>(pairMaskPtr + <usize>(i << 2), 0);
  }
}

export function addTermRule(lhs: i32, term: i32): void {
  const off: usize = <usize>(term << 2);
  store<u32>(termMaskPtr + off, load<u32>(termMaskPtr + off) | (<u32>1 << <u32>lhs));
}

export function addBinRule(lhs: i32, rhs1: i32, rhs2: i32): void {
  const idx: i32 = gBinCount;
  if (idx >= MAX_BIN_RULES) return;
  store<u8>(binLhsPtr + <usize>idx, <u8>lhs);
  store<u8>(binRhs1Ptr + <usize>idx, <u8>rhs1);
  store<u8>(binRhs2Ptr + <usize>idx, <u8>rhs2);
  gBinCount = idx + 1;

  const pOff: usize = <usize>(((rhs1 << 5) | rhs2) << 2);
  store<u32>(pairMaskPtr + pOff, load<u32>(pairMaskPtr + pOff) | (<u32>1 << <u32>lhs));
}

@inline export function getTermMask(term: i32): u32 {
  return load<u32>(termMaskPtr + <usize>(term << 2));
}

@inline export function getPairMask(b: i32, c: i32): u32 {
  return load<u32>(pairMaskPtr + <usize>(((b << 5) | c) << 2));
}

@inline export function getBinCount(): i32 {
  return gBinCount;
}

@inline export function getBinLhs(idx: i32): i32 {
  return <i32>load<u8>(binLhsPtr + <usize>idx);
}

@inline export function getBinRhs1(idx: i32): i32 {
  return <i32>load<u8>(binRhs1Ptr + <usize>idx);
}

@inline export function getBinRhs2(idx: i32): i32 {
  return <i32>load<u8>(binRhs2Ptr + <usize>idx);
}

@inline export function getStartNt(): i32 {
  return gStartNt;
}

@inline export function getNumNts(): i32 {
  return gNumNts;
}

// Grammar 1: Ambiguous arithmetic expression grammar in CNF
// Original CFG:
//   E -> E + E | E * E | ( E ) | x
// CNF conversion:
//   0: E, 1: P('+'), 2: M('*'), 3: L('('), 4: R(')'), 5: EP ('+' E), 6: EM ('*' E), 7: ER (E ')')
//   Rules:
//     E -> E EP | E EM | L ER | 'x'
//     EP -> P E
//     EM -> M E
//     ER -> E R
//     P -> '+', M -> '*', L -> '(', R -> ')'
// Terminals: 'x'=1, '+'=2, '*'=3, '('=4, ')'=5
export function loadArithCnf(): void {
  grammarReset(8, 0);
  addTermRule(0, 1); // E -> x
  addTermRule(1, 2); // P -> +
  addTermRule(2, 3); // M -> *
  addTermRule(3, 4); // L -> (
  addTermRule(4, 5); // R -> )

  addBinRule(5, 1, 0); // EP -> P E
  addBinRule(6, 2, 0); // EM -> M E
  addBinRule(7, 0, 4); // ER -> E R

  addBinRule(0, 0, 5); // E -> E EP
  addBinRule(0, 0, 6); // E -> E EM
  addBinRule(0, 3, 7); // E -> L ER
}

// Grammar 2: Dyck-2 balanced brackets in CNF
// Original: S -> S S | ( S ) | [ S ] | ( ) | [ ]
// NTs: 0: S, 1: LP('('), 2: RP(')'), 3: LB('['), 4: RB(']'), 5: SR(S ')'), 6: SB(S ']')
// Terminals: '('=1, ')'=2, '['=3, ']'=4
export function loadDyck2Cnf(): void {
  grammarReset(7, 0);
  addTermRule(1, 1);
  addTermRule(2, 2);
  addTermRule(3, 3);
  addTermRule(4, 4);

  addBinRule(5, 0, 2); // SR -> S )
  addBinRule(6, 0, 4); // SB -> S ]

  addBinRule(0, 0, 0); // S -> S S
  addBinRule(0, 1, 2); // S -> ( )
  addBinRule(0, 3, 4); // S -> [ ]
  addBinRule(0, 1, 5); // S -> ( SR
  addBinRule(0, 3, 6); // S -> [ SB
}

// Grammar 3: Boolean formula grammar in CNF
// Original: B -> B & B | B | B | ! B | ( B ) | T | F
// NTs: 0:B, 1:AND('&'), 2:OR('|'), 3:NOT('!'), 4:LP('('), 5:RP(')'), 6:BA(& B), 7:BO(| B), 8:BR(B ')')
// Terminals: T=1, F=2, '&'=3, '|'=4, '!'=5, '('=6, ')'=7
export function loadBoolCnf(): void {
  grammarReset(9, 0);
  addTermRule(0, 1); // B -> T
  addTermRule(0, 2); // B -> F
  addTermRule(1, 3); // AND -> &
  addTermRule(2, 4); // OR -> |
  addTermRule(3, 5); // NOT -> !
  addTermRule(4, 6); // LP -> (
  addTermRule(5, 7); // RP -> )

  addBinRule(6, 1, 0); // BA -> & B
  addBinRule(7, 2, 0); // BO -> | B
  addBinRule(8, 0, 5); // BR -> B )

  addBinRule(0, 0, 6); // B -> B BA
  addBinRule(0, 0, 7); // B -> B BO
  addBinRule(0, 3, 0); // B -> NOT B
  addBinRule(0, 4, 8); // B -> LP BR
}
