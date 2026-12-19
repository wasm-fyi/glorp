import { MAT_W, matOff, matZero } from "./linalg";

export function buildCycleC5(): i32 {
  const n: i32 = 5;
  matZero(MAT_W, n);
  for (let i: i32 = 0; i < n; i++) {
    const j = (i + 1) % n;
    store<f64>(MAT_W + matOff(i, j), 1.0);
    store<f64>(MAT_W + matOff(j, i), 1.0);
  }
  return n;
}

export function buildWeightedComplete(n: i32, seed: u64): i32 {
  matZero(MAT_W, n);
  let rng = seed;
  for (let i: i32 = 0; i < n; i++) {
    for (let j: i32 = i + 1; j < n; j++) {
      rng += 0x9e3779b97f4a7c15;
      let z = rng;
      z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
      z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
      z = z ^ (z >> 31);
      const w = 1.0 + <f64>(z % 9) * 0.25;
      store<f64>(MAT_W + matOff(i, j), w);
      store<f64>(MAT_W + matOff(j, i), w);
    }
  }
  return n;
}

export function buildToroidalGrid(rows: i32, cols: i32, seed: u64): i32 {
  const n = rows * cols;
  matZero(MAT_W, n);
  let rng = seed;
  for (let r: i32 = 0; r < rows; r++) {
    for (let c: i32 = 0; c < cols; c++) {
      const u = r * cols + c;
      const right = r * cols + ((c + 1) % cols);
      const down = ((r + 1) % rows) * cols + c;
      const diag = ((r + 1) % rows) * cols + ((c + 2) % cols);

      rng += 0x9e3779b97f4a7c15;
      const w1 = 1.0 + <f64>((rng >>> 8) & 7) * 0.5;
      const w2 = 1.0 + <f64>((rng >>> 16) & 7) * 0.5;
      const w3 = 0.75 + <f64>((rng >>> 24) & 3) * 0.5;

      store<f64>(MAT_W + matOff(u, right), w1);
      store<f64>(MAT_W + matOff(right, u), w1);
      store<f64>(MAT_W + matOff(u, down), w2);
      store<f64>(MAT_W + matOff(down, u), w2);
      if (u != diag) {
        store<f64>(MAT_W + matOff(u, diag), w3);
        store<f64>(MAT_W + matOff(diag, u), w3);
      }
    }
  }
  return n;
}

export function buildSparseExpander(n: i32, seed: u64): i32 {
  matZero(MAT_W, n);
  let rng = seed;
  for (let i: i32 = 0; i < n; i++) {
    const nbrs: i32[] = [
      (i + 1) % n,
      (i + 3) % n,
      (i + 7) % n,
      (i * 3 + 5) % n,
    ];
    for (let k: i32 = 0; k < nbrs.length; k++) {
      const j = nbrs[k];
      if (j == i) continue;
      rng += 0x9e3779b97f4a7c15;
      const w = 1.0 + <f64>((rng >>> 12) % 10) * 0.2;
      store<f64>(MAT_W + matOff(i, j), w);
      store<f64>(MAT_W + matOff(j, i), w);
    }
  }
  return n;
}
