let rngState: u64 = 0x9e3779b97f4a7c15;

export function seedRng(seed: u64): void {
  rngState = seed;
}

export function nextU64(): u64 {
  rngState += 0x9e3779b97f4a7c15;
  let z = rngState;
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
  return z ^ (z >> 31);
}

export function nextUniform(): f32 {
  const u = <u32>(nextU64() >> 40);
  return (<f32>u + 0.5) / 16777216.0;
}

export function fillWeights(ptr: usize, count: i32, scale: f32): void {
  for (let i: i32 = 0; i < count; i++) {
    const u = nextUniform() * 2.0 - 1.0;
    store<f32>(ptr + <usize>(i << 2), u * scale);
  }
}

export function zeroBuffer(ptr: usize, count: i32): void {
  for (let i: i32 = 0; i < count; i++) {
    store<f32>(ptr + <usize>(i << 2), 0.0);
  }
}

@inline
export function sigmoidf(x: f32): f32 {
  if (x > 16.0) return 1.0;
  if (x < -16.0) return 0.0;
  return 1.0 / (1.0 + Mathf.exp(-x));
}

@inline
export function tanhf(x: f32): f32 {
  if (x > 8.0) return 1.0;
  if (x < -8.0) return -1.0;
  const e2 = Mathf.exp(2.0 * x);
  return (e2 - 1.0) / (e2 + 1.0);
}

@inline
export function siluf(x: f32): f32 {
  return x * sigmoidf(x);
}

export function mix64(h: u64, x: u64): u64 {
  h ^= x;
  h *= 0x100000001b3;
  h ^= h >> 33;
  h *= 0xff51afd7ed558ccd;
  h ^= h >> 33;
  return h;
}

export function quantizeF32(v: f32): u64 {
  if (v > 64.0) v = 64.0;
  else if (v < -64.0) v = -64.0;
  const q = <i64>Math.round(<f64>v * 65536.0);
  return <u64>q;
}
