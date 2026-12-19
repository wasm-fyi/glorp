import "./abort";
import { MAT_BYTES, matGet, matVecSimd } from "./linalg_simd";
import { solveDareSDA } from "./dare_sda";
import { buildActiveSuspensionPlant, buildDoublePendulumPlant } from "./plants";

const AD: usize = memory.data(MAT_BYTES);
const BD: usize = memory.data(MAT_BYTES);
const Q_MAT: usize = memory.data(MAT_BYTES);
const R_MAT: usize = memory.data(MAT_BYTES);
const P_MAT: usize = memory.data(MAT_BYTES);
const K_MAT: usize = memory.data(MAT_BYTES);

const X_VEC: usize = memory.data(64);
const AX_VEC: usize = memory.data(64);
const BU_VEC: usize = memory.data(64);
const U_VEC: usize = memory.data(64);

@inline
function mix64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 1099511628211;
  return h ^ (h >> 33);
}

@inline
function quantMix(h: u64, val: f64, scale: f64): u64 {
  let s = val * scale;
  if (s > 2147483000.0) s = 2147483000.0;
  else if (s < -2147483000.0) s = -2147483000.0;
  const q = <i32>s;
  return mix64(h, <u64>(<u32>q));
}

function simulateClosedLoop(n: i32, m: i32, steps: i32, initAmp: f64, hash: u64): u64 {
  memory.fill(X_VEC, 0, 64);
  for (let i: i32 = 0; i < n; i++) {
    store<f64>(X_VEC + (<usize>i << 3), ((i & 1) == 0 ? initAmp : -0.5 * initAmp) / <f64>(1 + i));
  }

  for (let s: i32 = 0; s < steps; s++) {
    matVecSimd(K_MAT, X_VEC, U_VEC, m, n);
    for (let i: i32 = 0; i < m; i++) {
      store<f64>(U_VEC + (<usize>i << 3), -load<f64>(U_VEC + (<usize>i << 3)));
    }
    matVecSimd(AD, X_VEC, AX_VEC, n, n);
    matVecSimd(BD, U_VEC, BU_VEC, n, m);
    for (let i: i32 = 0; i < n; i++) {
      store<f64>(
        X_VEC + (<usize>i << 3),
        load<f64>(AX_VEC + (<usize>i << 3)) + load<f64>(BU_VEC + (<usize>i << 3))
      );
    }
    if ((s & 15) == 0) {
      for (let i: i32 = 0; i < n; i++) {
        hash = quantMix(hash, load<f64>(X_VEC + (<usize>i << 3)), 100000.0);
      }
    }
  }

  // Verify closed-loop state energy decayed cleanly
  let norm2: f64 = 0.0;
  for (let i: i32 = 0; i < n; i++) {
    const xi = load<f64>(X_VEC + (<usize>i << 3));
    norm2 += xi * xi;
  }
  if (norm2 > 1e-3 || isNaN<f64>(norm2)) {
    return 0xDEAD0002;
  }
  return hash;
}

export function benchmark(): u64 {
  let hash: u64 = 14695981039346656037;

  // 1. Solve DARE across 6 double-inverted-pendulum configurations + closed-loop stabilization
  for (let pIdx: i32 = 0; pIdx < 6; pIdx++) {
    const gScale = 0.85 + <f64>pIdx * 0.12;
    buildDoublePendulumPlant(AD, BD, Q_MAT, R_MAT, gScale);
    const res = solveDareSDA(AD, BD, Q_MAT, R_MAT, P_MAT, K_MAT, 6, 1);
    if (!res.converged) return 0xDEAD0001 ^ <u64>pIdx;

    for (let c: i32 = 0; c < 6; c++) {
      hash = quantMix(hash, matGet(K_MAT, 0, c), 10000.0);
      hash = quantMix(hash, matGet(P_MAT, c, c), 1000.0);
    }
    hash = mix64(hash, <u64>res.iters);
    hash = simulateClosedLoop(6, 1, 350, 0.18, hash);
    if (hash == 0xDEAD0002) return hash;
  }

  // 2. Solve DARE across 6 8-state 4-actuator active suspension stiffness schedules
  for (let sIdx: i32 = 0; sIdx < 6; sIdx++) {
    const sScale = 0.80 + <f64>sIdx * 0.15;
    buildActiveSuspensionPlant(AD, BD, Q_MAT, R_MAT, sScale);
    const res = solveDareSDA(AD, BD, Q_MAT, R_MAT, P_MAT, K_MAT, 8, 4);
    if (!res.converged) return 0xDEAD0010 ^ <u64>sIdx;

    for (let r: i32 = 0; r < 4; r++) {
      for (let c: i32 = 0; c < 8; c++) {
        hash = quantMix(hash, matGet(K_MAT, r, c), 10000.0);
      }
    }
    hash = mix64(hash, <u64>res.iters);
    hash = simulateClosedLoop(8, 4, 360, 0.12, hash);
    if (hash == 0xDEAD0002) return hash;
  }

  return hash;
}
