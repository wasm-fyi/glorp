// Static-memory binary MaxHeap and MinHeap for Slope-Trick breakpoints.
// Uses i64 breakpoints in fixed linear-memory buffers (zero GC / zero allocations).

export const HEAP_CAP: i32 = 32768;

const LEFT_BUF: usize = memory.data(HEAP_CAP * 8);
const RIGHT_BUF: usize = memory.data(HEAP_CAP * 8);

export let leftSize: i32 = 0;
export let rightSize: i32 = 0;

export function resetHeaps(): void {
  leftSize = 0;
  rightSize = 0;
}

export function clearRightHeap(): void {
  rightSize = 0;
}

export function clearLeftHeap(): void {
  leftSize = 0;
}

@inline
export function leftPeek(): i64 {
  return load<i64>(LEFT_BUF);
}

@inline
export function rightPeek(): i64 {
  return load<i64>(RIGHT_BUF);
}

export function leftPush(val: i64): void {
  let idx = leftSize;
  leftSize = idx + 1;
  while (idx > 0) {
    const parent = (idx - 1) >> 1;
    const pVal = load<i64>(LEFT_BUF + (<usize>parent << 3));
    if (pVal >= val) break;
    store<i64>(LEFT_BUF + (<usize>idx << 3), pVal);
    idx = parent;
  }
  store<i64>(LEFT_BUF + (<usize>idx << 3), val);
}

export function leftPop(): i64 {
  const top = load<i64>(LEFT_BUF);
  const n = leftSize - 1;
  leftSize = n;
  if (n > 0) {
    const last = load<i64>(LEFT_BUF + (<usize>n << 3));
    let idx: i32 = 0;
    const half = n >> 1;
    while (idx < half) {
      let child = (idx << 1) + 1;
      let cVal = load<i64>(LEFT_BUF + (<usize>child << 3));
      const right = child + 1;
      if (right < n) {
        const rVal = load<i64>(LEFT_BUF + (<usize>right << 3));
        if (rVal > cVal) {
          child = right;
          cVal = rVal;
        }
      }
      if (last >= cVal) break;
      store<i64>(LEFT_BUF + (<usize>idx << 3), cVal);
      idx = child;
    }
    store<i64>(LEFT_BUF + (<usize>idx << 3), last);
  }
  return top;
}

export function rightPush(val: i64): void {
  let idx = rightSize;
  rightSize = idx + 1;
  while (idx > 0) {
    const parent = (idx - 1) >> 1;
    const pVal = load<i64>(RIGHT_BUF + (<usize>parent << 3));
    if (pVal <= val) break;
    store<i64>(RIGHT_BUF + (<usize>idx << 3), pVal);
    idx = parent;
  }
  store<i64>(RIGHT_BUF + (<usize>idx << 3), val);
}

export function rightPop(): i64 {
  const top = load<i64>(RIGHT_BUF);
  const n = rightSize - 1;
  rightSize = n;
  if (n > 0) {
    const last = load<i64>(RIGHT_BUF + (<usize>n << 3));
    let idx: i32 = 0;
    const half = n >> 1;
    while (idx < half) {
      let child = (idx << 1) + 1;
      let cVal = load<i64>(RIGHT_BUF + (<usize>child << 3));
      const right = child + 1;
      if (right < n) {
        const rVal = load<i64>(RIGHT_BUF + (<usize>right << 3));
        if (rVal < cVal) {
          child = right;
          cVal = rVal;
        }
      }
      if (last <= cVal) break;
      store<i64>(RIGHT_BUF + (<usize>idx << 3), cVal);
      idx = child;
    }
    store<i64>(RIGHT_BUF + (<usize>idx << 3), last);
  }
  return top;
}
