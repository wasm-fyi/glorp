// Classical Ruge-Stueben Algebraic Multigrid (AMG) V/W-Cycle & AMG-PCG Benchmark Suite
// Pure Wasm 1.0 MVP, zero imports, 100% deterministic & idempotent across invocations.

import { arenaAllocF64, arenaReset, zeroF64 } from "./arena";
import { csrResetPool, vecNorm2, vecSubNorm2 } from "./csr";
import {
  assemble2DAnisotropicHeteroPDE,
  assemble3DAnisotropicPDE,
  assembleUnstructuredGraphStiffness
} from "./pde";
import {
  amgSetup,
  lastRelRes,
  numLevels,
  solveAMGPCG,
  solveStandaloneAMG,
  totalGridPts,
  totalOpNnz
} from "./solver";

@inline
function mix64(h: u64, v: u64): u64 {
  let x = h ^ (v + 0x9e3779b97f4a7c15);
  x = (x ^ (x >> 30)) * 0xbf58476d1ce4e5b9;
  x = (x ^ (x >> 27)) * 0x94d049bb133111eb;
  return x ^ (x >> 31);
}

// Diagnostic summary table in static linear memory: 5 solves x 48 bytes
// Per solve: [levels(i32), gridPts(i32), opNnz(i32), iters(i32), converged(i32), pad(i32), relRes(f64), relErr(f64), pad(f64)]
const DIAG_STRIDE: usize = 48;
const diagTable = memory.data(5 * 48);

// Quantize f64 solution vector to fixed-point i64 (1e-6 precision) and fold into checksum
function hashSolutionVector(
  slot: i32,
  xPtr: usize,
  uExactPtr: usize,
  n: i32,
  iters: i32,
  acc: u64
): u64 {
  const errNorm = vecSubNorm2(xPtr, uExactPtr, n);
  const exNorm = vecNorm2(uExactPtr, n);
  const relErr = exNorm > 1.0e-30 ? errNorm / exNorm : errNorm;

  // Verify genuine algebraic convergence (relRes < 1e-7 and relErr < 1e-6)
  const converged: bool = lastRelRes < 1.0e-7 && relErr < 1.0e-6;
  const convergedFlag: u64 = converged ? 0xA1600001 : 0xBAD00000;

  const base = diagTable + (<usize>slot) * DIAG_STRIDE;
  store<i32>(base + 0, numLevels);
  store<i32>(base + 4, totalGridPts);
  store<i32>(base + 8, totalOpNnz);
  store<i32>(base + 12, iters);
  store<i32>(base + 16, converged ? 1 : 0);
  store<f64>(base + 24, lastRelRes);
  store<f64>(base + 32, relErr);

  acc = mix64(acc, convergedFlag);
  acc = mix64(acc, <u64>numLevels);
  acc = mix64(acc, <u64>totalGridPts);
  acc = mix64(acc, <u64>totalOpNnz);
  acc = mix64(acc, <u64>iters);

  // Sample every 4th entry quantized at 1e6 scale for strict bit-exact determinism
  for (let i: i32 = 0; i < n; i += 4) {
    const val = load<f64>(xPtr + ((<usize>i) << 3)) + 0.0;
    const q = <i64>Math.round(val * 1000000.0);
    acc = mix64(acc, <u64>q);
  }
  return acc;
}

export function benchmark(): u64 {
  let acc: u64 = 0xcbf29ce484222325;

  // --------------------------------------------------------------------------
  // Suite 1: 2D Anisotropic Heterogeneous Diffusion-Reaction (32x32, N=1024)
  //          50x material jumps, 25:1 anisotropy, 9-pt stencil + interior hole
  //          Solved with BOTH standalone Ruge-Stueben V-cycle AND W-cycle!
  // --------------------------------------------------------------------------
  {
    arenaReset();
    csrResetPool();
    const nx: i32 = 32;
    const ny: i32 = 32;
    const n = nx * ny;
    const uExact = arenaAllocF64(n);
    const b = arenaAllocF64(n);
    const xV = arenaAllocF64(n);
    const xW = arenaAllocF64(n);

    const aId = assemble2DAnisotropicHeteroPDE(nx, ny, uExact, b);
    amgSetup(aId, 0.25, 24);

    // 1a. Standalone AMG V-cycle (gamma = 1)
    zeroF64(xV, n);
    const itersV = solveStandaloneAMG(xV, b, 1, 1, 1, 40, 1.0e-9);
    acc = hashSolutionVector(0, xV, uExact, n, itersV, acc);

    // 1b. Standalone AMG W-cycle (gamma = 2)
    zeroF64(xW, n);
    const itersW = solveStandaloneAMG(xW, b, 2, 1, 1, 30, 1.0e-9);
    acc = hashSolutionVector(1, xW, uExact, n, itersW, acc);
  }

  // --------------------------------------------------------------------------
  // Suite 2: Unstructured Irregular-Degree Planar FEM Stiffness Graph (N=1024)
  //          Jittered vertices, irregular degree 4..11, 12x jump interface
  //          Solved with AMG-Preconditioned Conjugate Gradient (AMG-PCG)
  // --------------------------------------------------------------------------
  {
    arenaReset();
    csrResetPool();
    const nx: i32 = 32;
    const ny: i32 = 32;
    const n = nx * ny;
    const uExact = arenaAllocF64(n);
    const b = arenaAllocF64(n);
    const x = arenaAllocF64(n);

    const aId = assembleUnstructuredGraphStiffness(nx, ny, uExact, b);
    amgSetup(aId, 0.25, 24);

    zeroF64(x, n);
    const itersPCG = solveAMGPCG(x, b, 1, 30, 1.0e-10);
    acc = hashSolutionVector(2, x, uExact, n, itersPCG, acc);
  }

  // --------------------------------------------------------------------------
  // Suite 3: 3D Variable-Coefficient Anisotropic Elliptic PDE (10x10x10, N=1000)
  //          10:4:1 anisotropy, 15x core inclusion, xy cross-couplings
  //          Solved with AMG-PCG (V-cycle preconditioner) AND standalone W-cycle
  // --------------------------------------------------------------------------
  {
    arenaReset();
    csrResetPool();
    const nx: i32 = 10;
    const ny: i32 = 10;
    const nz: i32 = 10;
    const n = nx * ny * nz;
    const uExact = arenaAllocF64(n);
    const b = arenaAllocF64(n);
    const xPcg = arenaAllocF64(n);
    const xW = arenaAllocF64(n);

    const aId = assemble3DAnisotropicPDE(nx, ny, nz, uExact, b);
    amgSetup(aId, 0.25, 24);

    zeroF64(xPcg, n);
    const itersPcg3D = solveAMGPCG(xPcg, b, 1, 30, 1.0e-10);
    acc = hashSolutionVector(3, xPcg, uExact, n, itersPcg3D, acc);

    zeroF64(xW, n);
    const itersW3D = solveStandaloneAMG(xW, b, 2, 1, 1, 30, 1.0e-9);
    acc = hashSolutionVector(4, xW, uExact, n, itersW3D, acc);
  }

  return acc;
}
