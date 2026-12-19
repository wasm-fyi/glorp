export const MAX_CITIES: i32 = 18;
export const DIST_PTR: usize = memory.data(MAX_CITIES * MAX_CITIES * 4);
const COORD_X_PTR: usize = memory.data(MAX_CITIES * 4);
const COORD_Y_PTR: usize = memory.data(MAX_CITIES * 4);

@inline
function nextRng(s: u64): u64 {
  let z = s + 0x9e3779b97f4a7c15;
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
  return z ^ (z >> 31);
}

@inline
export function getDist(n: i32, i: i32, j: i32): u32 {
  return load<u32>(DIST_PTR + (<usize>(i * n + j) << 2));
}

@inline
function setDist(n: i32, i: i32, j: i32, val: u32): void {
  store<u32>(DIST_PTR + (<usize>(i * n + j) << 2), val);
}

/**
 * Generates an n-city asymmetric distance matrix combining 2D Euclidean travel,
 * directional elevation/wind asymmetry, and one-way traffic congestion detours.
 */
export function generateAsymmetricTsp(n: i32, seed: u64, asymScale: i32): void {
  let s = seed;
  for (let i: i32 = 0; i < n; i++) {
    s = nextRng(s);
    const x = <i32>(s % 800);
    s = nextRng(s);
    const y = <i32>(s % 800);
    store<i32>(COORD_X_PTR + (<usize>i << 2), x);
    store<i32>(COORD_Y_PTR + (<usize>i << 2), y);
  }

  for (let i: i32 = 0; i < n; i++) {
    const xi = load<i32>(COORD_X_PTR + (<usize>i << 2));
    const yi = load<i32>(COORD_Y_PTR + (<usize>i << 2));
    for (let j: i32 = 0; j < n; j++) {
      if (i == j) {
        setDist(n, i, j, 0);
        continue;
      }
      const xj = load<i32>(COORD_X_PTR + (<usize>j << 2));
      const yj = load<i32>(COORD_Y_PTR + (<usize>j << 2));
      const dx = <f64>(xj - xi);
      const dy = <f64>(yj - yi);
      const euclid = <i32>Math.round(Math.sqrt(dx * dx + dy * dy));

      // Asymmetric directional elevation + wind + deterministic hash jitter
      let asym: i32 = 0;
      if (xj > xi) asym += asymScale * 7;
      if (yj < yi) asym += asymScale * 5;
      s = nextRng(s ^ (<u64>i << 16) ^ <u64>j);
      const jitter = <i32>(s % <u64>(20 + asymScale * 9));
      let d = euclid + asym + jitter;
      if (d < 10) d = 10;
      setDist(n, i, j, <u32>d);
    }
  }
}
