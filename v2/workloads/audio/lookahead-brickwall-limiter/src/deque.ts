// O(1) amortized sliding-maximum monotonic decreasing deque stored in static linear memory.

export const DEQUE_CAP: i32 = 256;
export const DEQUE_MASK: i32 = DEQUE_CAP - 1;

const DEQUE_IDX_BUF: usize = memory.data(DEQUE_CAP * 4);
const DEQUE_VAL_BUF: usize = memory.data(DEQUE_CAP * 4);

let dqHead: i32 = 0;
let dqTail: i32 = 0;

export function dequeReset(): void {
  dqHead = 0;
  dqTail = 0;
}

@inline
export function dequePushWindow(sampleIdx: i32, peakVal: f32, windowLen: i32): f32 {
  const expireBefore = sampleIdx - windowLen;
  while (dqHead < dqTail) {
    const frontIdx = load<i32>(DEQUE_IDX_BUF + (<usize>(dqHead & DEQUE_MASK) << 2));
    if (frontIdx <= expireBefore) {
      dqHead++;
    } else {
      break;
    }
  }

  while (dqHead < dqTail) {
    const backSlot = <usize>((dqTail - 1) & DEQUE_MASK) << 2;
    const backVal = load<f32>(DEQUE_VAL_BUF + backSlot);
    if (backVal <= peakVal) {
      dqTail--;
    } else {
      break;
    }
  }

  const slot = <usize>(dqTail & DEQUE_MASK) << 2;
  store<i32>(DEQUE_IDX_BUF + slot, sampleIdx);
  store<f32>(DEQUE_VAL_BUF + slot, peakVal);
  dqTail++;

  return load<f32>(DEQUE_VAL_BUF + (<usize>(dqHead & DEQUE_MASK) << 2));
}
