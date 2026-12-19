// Static linear-memory arena for pure zero-import, idempotent Wasm 1.0 execution.
const ARENA_BYTES: i32 = 512 * 1024;
const arenaBuf: usize = memory.data(ARENA_BYTES);
let arenaOff: usize = 0;

export function arenaReset(): void {
  arenaOff = 0;
}

export function arenaMark(): usize {
  return arenaOff;
}

export function arenaRestore(mark: usize): void {
  arenaOff = mark;
}

export function allocF64(count: i32): usize {
  const aligned = (arenaOff + 7) & ~<usize>7;
  const ptr = arenaBuf + aligned;
  arenaOff = aligned + ((<usize>count) << 3);
  return ptr;
}

export function allocI32(count: i32): usize {
  const aligned = (arenaOff + 3) & ~<usize>3;
  const ptr = arenaBuf + aligned;
  arenaOff = aligned + ((<usize>count) << 2);
  return ptr;
}

@inline
export function getF64(ptr: usize, idx: i32): f64 {
  return load<f64>(ptr + ((<usize>idx) << 3));
}

@inline
export function setF64(ptr: usize, idx: i32, val: f64): void {
  store<f64>(ptr + ((<usize>idx) << 3), val);
}

@inline
export function getI32(ptr: usize, idx: i32): i32 {
  return load<i32>(ptr + ((<usize>idx) << 2));
}

@inline
export function setI32(ptr: usize, idx: i32, val: i32): void {
  store<i32>(ptr + ((<usize>idx) << 2), val);
}
