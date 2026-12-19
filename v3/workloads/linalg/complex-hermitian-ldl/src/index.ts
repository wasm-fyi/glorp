import "./abort";
import {
  A_FACT_PTR,
  A_ORIG_PTR,
  B_VEC_PTR,
  PIVOT_PTR,
  X_VEC_PTR,
  cLoadIm,
  cLoadRe,
  cStore,
  hermitianRelResidual,
  matOff,
} from "./arena";
import { factorHermitianBK, solveHermitianBK } from "./hermitian_bk";

function splitmix64(state: u64): u64 {
  const z0 = state + 0x9E3779B97F4A7C15;
  let z = (z0 ^ (z0 >> 30)) * 0xBF58476D1CE4E5B9;
  z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
  return z ^ (z >> 31);
}

function mix64(h: u64, v: u64): u64 {
  let z = h ^ v;
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
  z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
  return z ^ (z >> 31);
}

function quantize(v: f64, scale: f64): i64 {
  const s = v * scale;
  return <i64>(s >= 0.0 ? s + 0.5 : s - 0.5);
}

/**
 * Synthesizes an indefinite complex Hermitian matrix modeling a multiport RF/Helmholtz
 * impedance system (with both positive and negative diagonal modes so 2x2 Bunch-Kaufman
 * pivots are actively exercised).
 */
function buildHermitianSystem(n: i32, mode: i32, seed: u64): void {
  let rng = seed;
  for (let i: i32 = 0; i < n; i++) {
    // Indefinite diagonal pattern (including near-zero diagonals to trigger 2x2 BK blocks)
    let diag: f64 = 0.0;
    if (mode == 0) {
      diag = ((i % 4) == 0 ? 0.08 : ((i % 2) == 0 ? 2.6 : -2.2)) + 0.15 * Math.sin(0.3 * <f64>i);
    } else if (mode == 1) {
      diag = ((i % 5) == 1 ? 0.02 : ((i < n / 2) ? 3.1 : -2.9));
    } else {
      diag = ((i % 3) == 0 ? -0.05 : ((i % 2) == 0 ? 1.85 : -1.75));
    }
    cStore(A_ORIG_PTR, i * n + i, diag, 0.0);

    for (let j: i32 = 0; j < i; j++) {
      rng = splitmix64(rng);
      const u1 = <f64>(rng >> 11) * (1.0 / 9007199254740992.0);
      rng = splitmix64(rng);
      const u2 = <f64>(rng >> 11) * (1.0 / 9007199254740992.0);
      const decay = 1.0 / (1.0 + 0.35 * <f64>(i - j));
      const re = decay * (0.9 * (u1 - 0.5) + 0.45 * Math.cos(0.41 * <f64>(i + j)));
      const im = decay * (0.9 * (u2 - 0.5) + 0.45 * Math.sin(0.29 * <f64>(i - j)));

      cStore(A_ORIG_PTR, i * n + j, re, im);
      cStore(A_ORIG_PTR, j * n + i, re, -im);
    }

    rng = splitmix64(rng);
    const br = Math.cos(0.25 * <f64>i) + 0.3 * (<f64>(rng >> 11) * (1.0 / 9007199254740992.0) - 0.5);
    rng = splitmix64(rng);
    const bi = Math.sin(0.37 * <f64>i) + 0.3 * (<f64>(rng >> 11) * (1.0 / 9007199254740992.0) - 0.5);
    cStore(B_VEC_PTR, i, br, bi);
  }

  memory.copy(A_FACT_PTR, A_ORIG_PTR, <usize>((n * n) << 4));
}

export function benchmark(): u64 {
  let acc: u64 = 0xCBF29CE484222325;
  const sizes: StaticArray<i32> = [32, 48, 64];

  for (let idx: i32 = 0; idx < 3; idx++) {
    const n = unchecked(sizes[idx]);
    buildHermitianSystem(n, idx, 0x9E3779B97F4A7C15 ^ (<u64>idx * 0x10001));

    const twoByTwo = factorHermitianBK(n);
    solveHermitianBK(n);
    const relRes = hermitianRelResidual(n);

    acc = mix64(acc, <u64>twoByTwo);
    acc = mix64(acc, <u64>quantize(relRes, 1e9));

    for (let i: i32 = 0; i < n; i++) {
      acc = mix64(acc, <u64>quantize(cLoadRe(X_VEC_PTR, i), 1e7));
      acc = mix64(acc, <u64>quantize(cLoadIm(X_VEC_PTR, i), 1e7));
      acc = mix64(acc, <u64>load<i32>(PIVOT_PTR + <usize>(i << 2)));
    }
  }

  return acc;
}
