// Fixed-capacity f64 ring buffer backed by static linear memory (zero runtime allocation).
// Header layout (48 bytes):
//   0: dataPtr (u32)
//   4: cap     (i32)
//   8: head    (i32)
//  12: count   (i32)
//  16: sum     (f64)
//  24: sumSq   (f64)
export const RING_STATE_BYTES: i32 = 32;

@inline
export function ringInit(statePtr: usize, dataPtr: usize, cap: i32): void {
  store<u32>(statePtr, <u32>dataPtr);
  store<i32>(statePtr + 4, cap);
  ringReset(statePtr);
}

export function ringReset(statePtr: usize): void {
  const dataPtr = <usize>load<u32>(statePtr);
  const cap = load<i32>(statePtr + 4);
  store<i32>(statePtr + 8, 0);
  store<i32>(statePtr + 12, 0);
  store<f64>(statePtr + 16, 0.0);
  store<f64>(statePtr + 24, 0.0);
  for (let i: i32 = 0; i < cap; i++) {
    store<f64>(dataPtr + (<usize>i << 3), 0.0);
  }
}

@inline
export function ringPush(statePtr: usize, val: f64): void {
  const dataPtr = <usize>load<u32>(statePtr);
  const cap = load<i32>(statePtr + 4);
  const head = load<i32>(statePtr + 8);
  let count = load<i32>(statePtr + 12);
  let sum = load<f64>(statePtr + 16);
  let sumSq = load<f64>(statePtr + 24);

  const slot = dataPtr + (<usize>head << 3);
  if (count == cap) {
    const old = load<f64>(slot);
    sum -= old;
    sumSq -= old * old;
  } else {
    count++;
    store<i32>(statePtr + 12, count);
  }
  store<f64>(slot, val);
  sum += val;
  sumSq += val * val;
  store<f64>(statePtr + 16, sum);
  store<f64>(statePtr + 24, sumSq);

  let next = head + 1;
  if (next == cap) next = 0;
  store<i32>(statePtr + 8, next);
}

@inline
export function ringMean(statePtr: usize): f64 {
  const count = load<i32>(statePtr + 12);
  if (count == 0) return 0.0;
  return load<f64>(statePtr + 16) / <f64>count;
}

@inline
export function ringStddev(statePtr: usize): f64 {
  const count = load<i32>(statePtr + 12);
  if (count == 0) return 0.0;
  const invN = 1.0 / <f64>count;
  const m = load<f64>(statePtr + 16) * invN;
  const v = load<f64>(statePtr + 24) * invN - m * m;
  return v > 0.0 ? Math.sqrt(v) : 0.0;
}
