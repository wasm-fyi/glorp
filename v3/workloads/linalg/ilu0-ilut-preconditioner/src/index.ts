import "./abort";
import {
  A_ROWPTR,
  ILU0_VALUES,
  L_ROWPTR,
  L_VALUES,
  U_ROWPTR,
  U_VALUES,
  VEC_B,
  VEC_T,
  VEC_X,
} from "./arena";
import { buildConvectionDiffusionCSR, computeRelativeResidual } from "./csr";
import { solveBiCGSTAB, solveGMRES } from "./gmres";
import { buildILU0 } from "./ilu0";
import { buildILUT } from "./ilut";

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

function hashF64Slice(acc: u64, ptr: usize, len: i32, stride: i32, scale: f64): u64 {
  let h = acc;
  for (let i: i32 = 0; i < len; i += stride) {
    h = mix64(h, <u64>quantize(load<f64>(ptr + <usize>(i << 3)), scale));
  }
  return h;
}

export function benchmark(): u64 {
  let acc: u64 = 0xCBF29CE484222325;

  // Test 1: 24x24 (n=576) convection-diffusion system: ILU(0) vs ILUT(p=8, tau=1e-3) + GMRES
  {
    const n = buildConvectionDiffusionCSR(24, 24, 18.0, 1.8, 0x9E3779B97F4A7C15);
    const nnzA = load<i32>(A_ROWPTR + <usize>(n << 2));

    buildILU0(n);
    const itersIlu0 = solveBiCGSTAB(n, 0, 120, 1e-10);
    const resIlu0 = computeRelativeResidual(n, VEC_X, VEC_B, VEC_T);
    acc = mix64(acc, <u64>itersIlu0);
    acc = mix64(acc, <u64>quantize(resIlu0, 1e10));
    acc = hashF64Slice(acc, ILU0_VALUES, nnzA, 4, 1e6);
    acc = hashF64Slice(acc, VEC_X, n, 1, 1e7);

    const nnzIlut = buildILUT(n, 8, 1e-3);
    const itersIlut = solveBiCGSTAB(n, 1, 120, 1e-10);
    const resIlut = computeRelativeResidual(n, VEC_X, VEC_B, VEC_T);
    acc = mix64(acc, <u64>nnzIlut);
    acc = mix64(acc, <u64>itersIlut);
    acc = mix64(acc, <u64>quantize(resIlut, 1e10));
    acc = hashF64Slice(acc, VEC_X, n, 1, 1e7);

    const itersGmres = solveGMRES(n, 1, 20, 5, 1e-10);
    const resGmres = computeRelativeResidual(n, VEC_X, VEC_B, VEC_T);
    acc = mix64(acc, <u64>itersGmres);
    acc = mix64(acc, <u64>quantize(resGmres, 1e10));
  }

  // Test 2: 32x32 (n=1024) strong-advection anisotropic system: ILU(0) vs ILUT(p=12, tau=1e-4)
  {
    const n = buildConvectionDiffusionCSR(32, 32, 32.0, 2.5, 0x517CC1B727220A95);
    buildILU0(n);
    const itersIlu0 = solveBiCGSTAB(n, 0, 160, 1e-10);
    const resIlu0 = computeRelativeResidual(n, VEC_X, VEC_B, VEC_T);
    acc = mix64(acc, <u64>itersIlu0);
    acc = mix64(acc, <u64>quantize(resIlu0, 1e10));

    const nnzIlut = buildILUT(n, 12, 1e-4);
    const itersIlut = solveBiCGSTAB(n, 1, 160, 1e-10);
    const resIlut = computeRelativeResidual(n, VEC_X, VEC_B, VEC_T);
    acc = mix64(acc, <u64>nnzIlut);
    acc = mix64(acc, <u64>itersIlut);
    acc = mix64(acc, <u64>quantize(resIlut, 1e10));
    const lNnz = load<i32>(L_ROWPTR + <usize>(n << 2));
    const uNnz = load<i32>(U_ROWPTR + <usize>(n << 2));
    acc = hashF64Slice(acc, L_VALUES, lNnz, 4, 1e5);
    acc = hashF64Slice(acc, U_VALUES, uNnz, 4, 1e5);
    acc = hashF64Slice(acc, VEC_X, n, 2, 1e7);
  }

  return acc;
}
