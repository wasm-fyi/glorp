// Dynamic Markov Compression (DMC) bitwise state-transition cloning automaton

export const MAX_STATES: u32 = 8192;
const INIT_COUNT: u32 = 16;
const COUNT_STEP: u32 = 16;
const MAX_NODE_TOTAL: u32 = 0x200000;
const CLONE_THRESH_A: u32 = 32;
const CLONE_THRESH_B: u32 = 32;

// Static state arrays in linear memory (zero GC / allocator dependencies)
const next0Buf = memory.data(MAX_STATES * 2); // u16[8192]
const next1Buf = memory.data(MAX_STATES * 2); // u16[8192]
const c0Buf = memory.data(MAX_STATES * 4);    // u32[8192]
const c1Buf = memory.data(MAX_STATES * 4);    // u32[8192]

export let numStates: u32 = 0;
export let currState: u32 = 0;
export let totalClones: u32 = 0;
export let totalResets: u32 = 0;

@inline
function getNext0(s: u32): u32 {
  return <u32>load<u16>(next0Buf + (s << 1));
}

@inline
function getNext1(s: u32): u32 {
  return <u32>load<u16>(next1Buf + (s << 1));
}

@inline
function setNext0(s: u32, v: u32): void {
  store<u16>(next0Buf + (s << 1), <u16>v);
}

@inline
function setNext1(s: u32, v: u32): void {
  store<u16>(next1Buf + (s << 1), <u16>v);
}

@inline
function getC0(s: u32): u32 {
  return load<u32>(c0Buf + (s << 2));
}

@inline
function getC1(s: u32): u32 {
  return load<u32>(c1Buf + (s << 2));
}

@inline
function setC0(s: u32, v: u32): void {
  store<u32>(c0Buf + (s << 2), v);
}

@inline
function setC1(s: u32, v: u32): void {
  store<u32>(c1Buf + (s << 2), v);
}

function resetGraph(): void {
  // Build 255-node 8-bit prefix tree:
  // Nodes 0..126 branch to 2*i+1 (bit 0) and 2*i+2 (bit 1);
  // Leaves 127..254 wrap back to root 0 on both bits.
  for (let i: u32 = 0; i < 127; i++) {
    setNext0(i, (i << 1) + 1);
    setNext1(i, (i << 1) + 2);
    setC0(i, INIT_COUNT);
    setC1(i, INIT_COUNT);
  }
  for (let i: u32 = 127; i < 255; i++) {
    setNext0(i, 0);
    setNext1(i, 0);
    setC0(i, INIT_COUNT);
    setC1(i, INIT_COUNT);
  }
  numStates = 255;
  currState = 0;
}

export function initDmc(): void {
  totalClones = 0;
  totalResets = 0;
  resetGraph();
}

// Returns fixed-point probability of bit 0 in [1, 4095] (out of 4096)
@inline
export function predictP0(): u32 {
  const c0 = getC0(currState);
  const c1 = getC1(currState);
  const tot = c0 + c1;
  let p = (c0 << 12) / tot;
  if (p < 1) p = 1;
  if (p > 4095) p = 4095;
  return p;
}

export function updateDmc(bit: u32): void {
  const s = currState;
  let c0 = getC0(s);
  let c1 = getC1(s);
  let transCount: u32;
  let next: u32;

  if (bit == 0) {
    c0 += COUNT_STEP;
    setC0(s, c0);
    transCount = c0;
    next = getNext0(s);
  } else {
    c1 += COUNT_STEP;
    setC1(s, c1);
    transCount = c1;
    next = getNext1(s);
  }

  if (c0 + c1 >= MAX_NODE_TOTAL) {
    setC0(s, (c0 >> 1) | 1);
    setC1(s, (c1 >> 1) | 1);
  }

  const nextC0 = getC0(next);
  const nextC1 = getC1(next);
  const nextTotal = nextC0 + nextC1;

  if (transCount > CLONE_THRESH_A && nextTotal > transCount + CLONE_THRESH_B) {
    if (numStates < MAX_STATES) {
      const clone = numStates;
      numStates = clone + 1;
      totalClones++;

      if (bit == 0) {
        setNext0(s, clone);
      } else {
        setNext1(s, clone);
      }

      // Split outgoing counts proportionally to incoming transition share
      let cloneC0 = <u32>((<u64>nextC0 * <u64>transCount) / <u64>nextTotal);
      let cloneC1 = <u32>((<u64>nextC1 * <u64>transCount) / <u64>nextTotal);
      if (cloneC0 < 1) cloneC0 = 1;
      if (cloneC1 < 1) cloneC1 = 1;
      let remC0 = nextC0 > cloneC0 ? nextC0 - cloneC0 : 1;
      let remC1 = nextC1 > cloneC1 ? nextC1 - cloneC1 : 1;

      setC0(clone, cloneC0);
      setC1(clone, cloneC1);
      setC0(next, remC0);
      setC1(next, remC1);
      setNext0(clone, getNext0(next));
      setNext1(clone, getNext1(next));

      currState = clone;
      return;
    } else {
      totalResets++;
      resetGraph();
      return;
    }
  }

  currState = next;
}
