// Exact L-Tromino (3-cell L-shaped) Tiling Counter via broken-profile bitmask DP.
// Profile state = (cur << rows) | nxt, where:
//   cur: R-bit mask of cells in current column already covered by trominoes from earlier cells
//   nxt: R-bit mask of cells in next column already covered by trominoes placed in current column.
// Uses sparse active-state list over static buffer so only reachable states are iterated.

import { arenaAllocU32, arenaAllocU64, arenaMark, arenaRewind, zeroU64 } from "./arena";

@inline
function isFree(blockedPtr: usize, rows: i32, cols: i32, r: i32, c: i32): bool {
  if (r < 0 || r >= rows || c < 0 || c >= cols) return false;
  return load<u8>(blockedPtr + <usize>(c * rows + r)) == 0;
}

export function countTrominoTilings(rows: i32, cols: i32, blockedPtr: usize): u64 {
  const mark = arenaMark();
  const stateCount = 1 << (2 * rows);
  const fullMask = (1 << rows) - 1;

  let curDp = arenaAllocU64(stateCount);
  let nxtDp = arenaAllocU64(stateCount);
  let curActive = arenaAllocU32(stateCount);
  let nxtActive = arenaAllocU32(stateCount);

  zeroU64(curDp, stateCount);
  store<u64>(curDp, 1);
  store<u32>(curActive, 0);
  let curLen: i32 = 1;

  for (let c = 0; c < cols; c++) {
    for (let r = 0; r < rows; r++) {
      let nxtLen: i32 = 0;
      const cellBlocked = !isFree(blockedPtr, rows, cols, r, c);
      const downFree = isFree(blockedPtr, rows, cols, r + 1, c);
      const rightFree = isFree(blockedPtr, rows, cols, r, c + 1);
      const downRightFree = isFree(blockedPtr, rows, cols, r + 1, c + 1);
      const upRightFree = isFree(blockedPtr, rows, cols, r - 1, c + 1);

      const bitR = 1 << r;
      const bitDown = 1 << (r + 1);
      const bitUp = r > 0 ? (1 << (r - 1)) : 0;

      for (let i = 0; i < curLen; i++) {
        const s = <i32>load<u32>(curActive + ((<usize>i) << 2));
        const ways = load<u64>(curDp + ((<usize>s) << 3));
        store<u64>(curDp + ((<usize>s) << 3), 0);
        if (ways == 0) continue;

        const cur = (s >> rows) & fullMask;
        const nxt = s & fullMask;

        if (cellBlocked) {
          if ((cur & bitR) == 0) {
            const ns = (cur << rows) | nxt;
            const p = nxtDp + ((<usize>ns) << 3);
            const prev = load<u64>(p);
            if (prev == 0) {
              store<u32>(nxtActive + ((<usize>nxtLen) << 2), <u32>ns);
              nxtLen++;
            }
            store<u64>(p, prev + ways);
          }
          continue;
        }

        if ((cur & bitR) != 0) {
          // Already covered by earlier tromino; clear bit r
          const ncur = cur ^ bitR;
          const ns = (ncur << rows) | nxt;
          const p = nxtDp + ((<usize>ns) << 3);
          const prev = load<u64>(p);
          if (prev == 0) {
            store<u32>(nxtActive + ((<usize>nxtLen) << 2), <u32>ns);
            nxtLen++;
          }
          store<u64>(p, prev + ways);
          continue;
        }

        // Must place one of the 4 L-trominoes whose lexicographically smallest cell is (r, c)
        // 1: (r, c), (r+1, c), (r, c+1)
        if (downFree && rightFree && (cur & bitDown) == 0 && (nxt & bitR) == 0) {
          const ncur = cur | bitDown;
          const nnxt = nxt | bitR;
          const ns = (ncur << rows) | nnxt;
          const p = nxtDp + ((<usize>ns) << 3);
          const prev = load<u64>(p);
          if (prev == 0) {
            store<u32>(nxtActive + ((<usize>nxtLen) << 2), <u32>ns);
            nxtLen++;
          }
          store<u64>(p, prev + ways);
        }

        // 2: (r, c), (r+1, c), (r+1, c+1)
        if (downFree && downRightFree && (cur & bitDown) == 0 && (nxt & bitDown) == 0) {
          const ncur = cur | bitDown;
          const nnxt = nxt | bitDown;
          const ns = (ncur << rows) | nnxt;
          const p = nxtDp + ((<usize>ns) << 3);
          const prev = load<u64>(p);
          if (prev == 0) {
            store<u32>(nxtActive + ((<usize>nxtLen) << 2), <u32>ns);
            nxtLen++;
          }
          store<u64>(p, prev + ways);
        }

        // 3: (r, c), (r, c+1), (r+1, c+1)
        if (rightFree && downRightFree && (nxt & bitR) == 0 && (nxt & bitDown) == 0) {
          const nnxt = nxt | bitR | bitDown;
          const ns = (cur << rows) | nnxt;
          const p = nxtDp + ((<usize>ns) << 3);
          const prev = load<u64>(p);
          if (prev == 0) {
            store<u32>(nxtActive + ((<usize>nxtLen) << 2), <u32>ns);
            nxtLen++;
          }
          store<u64>(p, prev + ways);
        }

        // 4: (r, c), (r-1, c+1), (r, c+1)
        if (upRightFree && rightFree && (nxt & bitUp) == 0 && (nxt & bitR) == 0) {
          const nnxt = nxt | bitUp | bitR;
          const ns = (cur << rows) | nnxt;
          const p = nxtDp + ((<usize>ns) << 3);
          const prev = load<u64>(p);
          if (prev == 0) {
            store<u32>(nxtActive + ((<usize>nxtLen) << 2), <u32>ns);
            nxtLen++;
          }
          store<u64>(p, prev + ways);
        }
      }

      const tmpDp = curDp;
      curDp = nxtDp;
      nxtDp = tmpDp;
      const tmpAct = curActive;
      curActive = nxtActive;
      nxtActive = tmpAct;
      curLen = nxtLen;
    }

    // End of column c: cur must be 0, shift nxt -> cur
    let shiftedLen: i32 = 0;
    for (let i = 0; i < curLen; i++) {
      const s = <i32>load<u32>(curActive + ((<usize>i) << 2));
      const ways = load<u64>(curDp + ((<usize>s) << 3));
      store<u64>(curDp + ((<usize>s) << 3), 0);
      if (ways == 0) continue;

      const cur = (s >> rows) & fullMask;
      const nxt = s & fullMask;
      if (cur == 0) {
        const ns = nxt << rows;
        store<u64>(nxtDp + ((<usize>ns) << 3), ways);
        store<u32>(nxtActive + ((<usize>shiftedLen) << 2), <u32>ns);
        shiftedLen++;
      }
    }

    const tmpDp = curDp;
    curDp = nxtDp;
    nxtDp = tmpDp;
    const tmpAct = curActive;
    curActive = nxtActive;
    nxtActive = tmpAct;
    curLen = shiftedLen;
  }

  let ans: u64 = 0;
  for (let i = 0; i < curLen; i++) {
    const s = <i32>load<u32>(curActive + ((<usize>i) << 2));
    if (s == 0) {
      ans += load<u64>(curDp);
    }
    store<u64>(curDp + ((<usize>s) << 3), 0);
  }

  arenaRewind(mark);
  return ans;
}
