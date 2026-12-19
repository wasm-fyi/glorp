// Exact Hamiltonian Cycle Counter on Rectangular / Obstructed Grids
// via Plug-DP (base-4 bracket encoding over R+1 frontier plugs) with open-addressed hash maps.

import { arenaAllocU32, arenaAllocU64, arenaMark, arenaRewind, fillI32 } from "./arena";

const HASH_BITS: i32 = 14;
const HASH_CAP: i32 = 1 << HASH_BITS; // 16384 slots
const HASH_MASK: i32 = HASH_CAP - 1;

@inline
function getPlug(state: u32, idx: i32): u32 {
  return (state >> (<u32>(idx << 1))) & 3;
}

@inline
function setPlug(state: u32, idx: i32, val: u32): u32 {
  const shift = <u32>(idx << 1);
  return (state & ~((<u32>3) << shift)) | (val << shift);
}

@inline
function hashKey(k: u32): i32 {
  let x = k * 0x9e3779b1;
  x ^= x >> 16;
  return <i32>(x & <u32>HASH_MASK);
}

function insertState(
  tableHead: usize,
  keys: usize,
  vals: usize,
  lenPtr: usize,
  state: u32,
  ways: u64
): void {
  let h = hashKey(state);
  while (true) {
    const idx = load<i32>(tableHead + ((<usize>h) << 2));
    if (idx < 0) {
      const n = load<i32>(lenPtr);
      store<i32>(tableHead + ((<usize>h) << 2), n);
      store<u32>(keys + ((<usize>n) << 2), state);
      store<u64>(vals + ((<usize>n) << 3), ways);
      store<i32>(lenPtr, n + 1);
      return;
    }
    if (load<u32>(keys + ((<usize>idx) << 2)) == state) {
      const p = vals + ((<usize>idx) << 3);
      store<u64>(p, load<u64>(p) + ways);
      return;
    }
    h = (h + 1) & HASH_MASK;
  }
}

@inline
function isFree(blockedPtr: usize, rows: i32, cols: i32, r: i32, c: i32): bool {
  if (r < 0 || r >= rows || c < 0 || c >= cols) return false;
  return load<u8>(blockedPtr + <usize>(c * rows + r)) == 0;
}

export function countHamiltonianCycles(rows: i32, cols: i32, blockedPtr: usize): u64 {
  let lastR: i32 = -1;
  let lastC: i32 = -1;
  let freeCount: i32 = 0;
  for (let c = 0; c < cols; c++) {
    for (let r = 0; r < rows; r++) {
      if (isFree(blockedPtr, rows, cols, r, c)) {
        lastR = r;
        lastC = c;
        freeCount++;
      }
    }
  }
  if (freeCount < 4) return 0;

  const mark = arenaMark();
  let curHead = arenaAllocU32(HASH_CAP);
  let nxtHead = arenaAllocU32(HASH_CAP);
  let curKeys = arenaAllocU32(HASH_CAP);
  let nxtKeys = arenaAllocU32(HASH_CAP);
  let curVals = arenaAllocU64(HASH_CAP);
  let nxtVals = arenaAllocU64(HASH_CAP);
  const lenBox = arenaAllocU32(1);

  fillI32(curHead, HASH_CAP, -1);
  store<i32>(lenBox, 0);
  insertState(curHead, curKeys, curVals, lenBox, 0, 1);
  let curLen = load<i32>(lenBox);

  const plugMask: u32 = (<u32>1 << <u32>(2 * (rows + 1))) - 1;
  let totalCycles: u64 = 0;

  for (let c = 0; c < cols; c++) {
    for (let r = 0; r < rows; r++) {
      fillI32(nxtHead, HASH_CAP, -1);
      store<i32>(lenBox, 0);

      const cellFree = isFree(blockedPtr, rows, cols, r, c);
      const rightFree = isFree(blockedPtr, rows, cols, r, c + 1);
      const downFree = isFree(blockedPtr, rows, cols, r + 1, c);
      const isLast = (r == lastR && c == lastC);

      for (let i = 0; i < curLen; i++) {
        const st = load<u32>(curKeys + ((<usize>i) << 2));
        const ways = load<u64>(curVals + ((<usize>i) << 3));
        if (ways == 0) continue;

        const U = getPlug(st, r);
        const L = getPlug(st, r + 1);

        if (!cellFree) {
          if (U == 0 && L == 0) {
            insertState(nxtHead, nxtKeys, nxtVals, lenBox, st, ways);
          }
          continue;
        }

        const base = setPlug(setPlug(st, r, 0), r + 1, 0);

        if (U == 0 && L == 0) {
          // Create new U-turn component going right (plug r = '(' = 1) and down (plug r+1 = ')' = 2)
          if (rightFree && downFree) {
            const ns = setPlug(setPlug(base, r, 1), r + 1, 2);
            insertState(nxtHead, nxtKeys, nxtVals, lenBox, ns, ways);
          }
        } else if (U != 0 && L == 0) {
          // Continue down or turn right
          if (downFree) {
            insertState(nxtHead, nxtKeys, nxtVals, lenBox, setPlug(base, r + 1, U), ways);
          }
          if (rightFree) {
            insertState(nxtHead, nxtKeys, nxtVals, lenBox, setPlug(base, r, U), ways);
          }
        } else if (U == 0 && L != 0) {
          // Continue right or turn down
          if (rightFree) {
            insertState(nxtHead, nxtKeys, nxtVals, lenBox, setPlug(base, r, L), ways);
          }
          if (downFree) {
            insertState(nxtHead, nxtKeys, nxtVals, lenBox, setPlug(base, r + 1, L), ways);
          }
        } else if (U == 1 && L == 1) {
          // Merge '(' at r and '(' at r+1 -> find matching ')' of L to the right and flip to '('
          let depth: i32 = 1;
          for (let k = r + 2; k <= rows; k++) {
            const pk = getPlug(st, k);
            if (pk == 1) depth++;
            else if (pk == 2) {
              depth--;
              if (depth == 0) {
                insertState(nxtHead, nxtKeys, nxtVals, lenBox, setPlug(base, k, 1), ways);
                break;
              }
            }
          }
        } else if (U == 2 && L == 2) {
          // Merge ')' at r and ')' at r+1 -> find matching '(' of U to the left and flip to ')'
          let depth: i32 = 1;
          for (let k = r - 1; k >= 0; k--) {
            const pk = getPlug(st, k);
            if (pk == 2) depth++;
            else if (pk == 1) {
              depth--;
              if (depth == 0) {
                insertState(nxtHead, nxtKeys, nxtVals, lenBox, setPlug(base, k, 2), ways);
                break;
              }
            }
          }
        } else if (U == 2 && L == 1) {
          // Join ')' at r and '(' at r+1 -> merges two paths without changing remaining brackets
          insertState(nxtHead, nxtKeys, nxtVals, lenBox, base, ways);
        } else if (U == 1 && L == 2) {
          // Close a Hamiltonian cycle! Only valid at the last free cell with no other plugs remaining
          if (isLast && base == 0) {
            totalCycles += ways;
          }
        }
      }

      const th = curHead; curHead = nxtHead; nxtHead = th;
      const tk = curKeys; curKeys = nxtKeys; nxtKeys = tk;
      const tv = curVals; curVals = nxtVals; nxtVals = tv;
      curLen = load<i32>(lenBox);
    }

    // End of column c: require bottom vertical plug (index rows) == 0, shift plugs up by 1 slot
    fillI32(nxtHead, HASH_CAP, -1);
    store<i32>(lenBox, 0);
    for (let i = 0; i < curLen; i++) {
      const st = load<u32>(curKeys + ((<usize>i) << 2));
      const ways = load<u64>(curVals + ((<usize>i) << 3));
      if (getPlug(st, rows) == 0) {
        const shifted = (st << 2) & plugMask;
        insertState(nxtHead, nxtKeys, nxtVals, lenBox, shifted, ways);
      }
    }
    const th = curHead; curHead = nxtHead; nxtHead = th;
    const tk = curKeys; curKeys = nxtKeys; nxtKeys = tk;
    const tv = curVals; curVals = nxtVals; nxtVals = tv;
    curLen = load<i32>(lenBox);
  }

  arenaRewind(mark);
  return totalCycles;
}
