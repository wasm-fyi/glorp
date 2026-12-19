@inline
export function getF64(base: usize, idx: i32): f64 {
  return load<f64>(base + <usize>(idx << 3));
}

@inline
export function setF64(base: usize, idx: i32, val: f64): void {
  store<f64>(base + <usize>(idx << 3), val);
}

@inline
export function addF64(base: usize, idx: i32, delta: f64): void {
  const ptr: usize = base + <usize>(idx << 3);
  store<f64>(ptr, load<f64>(ptr) + delta);
}

@inline
export function getI32(base: usize, idx: i32): i32 {
  return load<i32>(base + <usize>(idx << 2));
}

@inline
export function setI32(base: usize, idx: i32, val: i32): void {
  store<i32>(base + <usize>(idx << 2), val);
}

@inline
export function getU8(base: usize, idx: i32): u8 {
  return load<u8>(base + <usize>idx);
}

@inline
export function setU8(base: usize, idx: i32, val: u8): void {
  store<u8>(base + <usize>idx, val);
}
