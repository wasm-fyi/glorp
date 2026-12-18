import {
  MAX_BLOCKS,
  numBlocks,
  getSuccCnt,
  getSucc,
  getPredCnt,
  getPred,
} from "./ir";

const VIS_PTR: usize = memory.data(MAX_BLOCKS * 4);
const PO_PTR: usize = memory.data(MAX_BLOCKS * 4);
const RPO_ORDER_PTR: usize = memory.data(MAX_BLOCKS * 4);
const RPO_NUM_PTR: usize = memory.data(MAX_BLOCKS * 4);
const IDOM_PTR: usize = memory.data(MAX_BLOCKS * 4);
const CHILD_HEAD_PTR: usize = memory.data(MAX_BLOCKS * 4);
const CHILD_NEXT_PTR: usize = memory.data(MAX_BLOCKS * 4);
const TIN_PTR: usize = memory.data(MAX_BLOCKS * 4);
const TOUT_PTR: usize = memory.data(MAX_BLOCKS * 4);
const STK_U_PTR: usize = memory.data(MAX_BLOCKS * 4);
const STK_S_PTR: usize = memory.data(MAX_BLOCKS * 4);

@inline function arrGet(ptr: usize, i: i32): i32 { return load<i32>(ptr + <usize>(i << 2)); }
@inline function arrSet(ptr: usize, i: i32, v: i32): void { store<i32>(ptr + <usize>(i << 2), v); }

export function getIdom(b: i32): i32 { return arrGet(IDOM_PTR, b); }
export function getTin(b: i32): i32 { return arrGet(TIN_PTR, b); }
export function getTout(b: i32): i32 { return arrGet(TOUT_PTR, b); }
export function getRpoNum(b: i32): i32 { return arrGet(RPO_NUM_PTR, b); }

export function dominates(a: i32, b: i32): bool {
  const ta: i32 = arrGet(TIN_PTR, a);
  const tb: i32 = arrGet(TIN_PTR, b);
  if (ta == 0 || tb == 0) return false;
  return ta <= tb && arrGet(TOUT_PTR, b) <= arrGet(TOUT_PTR, a);
}

function intersect(b1: i32, b2: i32): i32 {
  let f1: i32 = b1;
  let f2: i32 = b2;
  while (f1 != f2) {
    while (arrGet(RPO_NUM_PTR, f1) > arrGet(RPO_NUM_PTR, f2)) {
      f1 = arrGet(IDOM_PTR, f1);
    }
    while (arrGet(RPO_NUM_PTR, f2) > arrGet(RPO_NUM_PTR, f1)) {
      f2 = arrGet(IDOM_PTR, f2);
    }
  }
  return f1;
}

export function computeDominators(): void {
  const n: i32 = numBlocks;
  for (let i: i32 = 0; i < n; i++) {
    arrSet(VIS_PTR, i, 0);
    arrSet(RPO_NUM_PTR, i, -1);
    arrSet(IDOM_PTR, i, -1);
    arrSet(CHILD_HEAD_PTR, i, -1);
    arrSet(CHILD_NEXT_PTR, i, -1);
    arrSet(TIN_PTR, i, 0);
    arrSet(TOUT_PTR, i, 0);
  }

  let poLen: i32 = 0;
  let sp: i32 = 1;
  arrSet(VIS_PTR, 0, 1);
  arrSet(STK_U_PTR, 0, 0);
  arrSet(STK_S_PTR, 0, 0);

  while (sp > 0) {
    const u: i32 = arrGet(STK_U_PTR, sp - 1);
    const si: i32 = arrGet(STK_S_PTR, sp - 1);
    const sc: i32 = getSuccCnt(u);
    if (si >= sc) {
      arrSet(PO_PTR, poLen++, u);
      sp--;
      continue;
    }
    arrSet(STK_S_PTR, sp - 1, si + 1);
    const v: i32 = getSucc(u, si);
    if (arrGet(VIS_PTR, v) == 0) {
      arrSet(VIS_PTR, v, 1);
      arrSet(STK_U_PTR, sp, v);
      arrSet(STK_S_PTR, sp, 0);
      sp++;
    }
  }

  for (let i: i32 = 0; i < poLen; i++) {
    const b: i32 = arrGet(PO_PTR, poLen - 1 - i);
    arrSet(RPO_ORDER_PTR, i, b);
    arrSet(RPO_NUM_PTR, b, i);
  }

  arrSet(IDOM_PTR, 0, 0);
  let changed: bool = true;
  while (changed) {
    changed = false;
    for (let idx: i32 = 1; idx < poLen; idx++) {
      const b: i32 = arrGet(RPO_ORDER_PTR, idx);
      const pc: i32 = getPredCnt(b);
      let newIdom: i32 = -1;
      for (let pi: i32 = 0; pi < pc; pi++) {
        const p: i32 = getPred(b, pi);
        if (arrGet(RPO_NUM_PTR, p) >= 0 && arrGet(IDOM_PTR, p) != -1) {
          if (newIdom == -1) newIdom = p;
          else newIdom = intersect(p, newIdom);
        }
      }
      if (newIdom != -1 && arrGet(IDOM_PTR, b) != newIdom) {
        arrSet(IDOM_PTR, b, newIdom);
        changed = true;
      }
    }
  }

  for (let idx: i32 = poLen - 1; idx >= 1; idx--) {
    const w: i32 = arrGet(RPO_ORDER_PTR, idx);
    const p: i32 = arrGet(IDOM_PTR, w);
    if (p >= 0 && p != w) {
      arrSet(CHILD_NEXT_PTR, w, arrGet(CHILD_HEAD_PTR, p));
      arrSet(CHILD_HEAD_PTR, p, w);
    }
  }

  // Euler tour for O(1) dominance queries
  let timer: i32 = 1;
  sp = 1;
  arrSet(STK_U_PTR, 0, 0);
  arrSet(STK_S_PTR, 0, arrGet(CHILD_HEAD_PTR, 0));
  arrSet(TIN_PTR, 0, timer++);

  while (sp > 0) {
    const u: i32 = arrGet(STK_U_PTR, sp - 1);
    const c: i32 = arrGet(STK_S_PTR, sp - 1);
    if (c < 0) {
      arrSet(TOUT_PTR, u, timer++);
      sp--;
      continue;
    }
    arrSet(STK_S_PTR, sp - 1, arrGet(CHILD_NEXT_PTR, c));
    arrSet(TIN_PTR, c, timer++);
    arrSet(STK_U_PTR, sp, c);
    arrSet(STK_S_PTR, sp, arrGet(CHILD_HEAD_PTR, c));
    sp++;
  }
}
