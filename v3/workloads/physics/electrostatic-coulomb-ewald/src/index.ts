import "./abort";
import {
  CHARGE_PTR,
  FRC_X_PTR,
  FRC_Y_PTR,
  FRC_Z_PTR,
  clearForces,
  loadF64,
} from "./arena";
import {
  CrystalBox,
  buildCaF2Crystal,
  buildCsClCrystal,
  buildNaClCrystal,
} from "./crystal";
import { computeRealSpaceEwald } from "./ewald_real";
import {
  EwaldResult,
  buildReciprocalLattice,
  computeReciprocalAndSelf,
} from "./ewald_recip";

function mix64(h: u64, v: u64): u64 {
  let z = h ^ v;
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
  z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
  return z ^ (z >> 31);
}

function quantize(v: f64, scale: f64): u64 {
  if (!isFinite(v)) return 0;
  let s = v * scale;
  if (s > 1e15) s = 1e15;
  if (s < -1e15) s = -1e15;
  return <u64>(<i64>(s >= 0.0 ? s + 0.5 : s - 0.5));
}

function solveEwald(box: CrystalBox, alpha: f64, rCut: f64, nMax: i32): EwaldResult {
  clearForces(box.n);
  const uReal = computeRealSpaceEwald(box.n, box.boxL, alpha, rCut);
  const kCount = buildReciprocalLattice(box.boxL, nMax, alpha);
  return computeReciprocalAndSelf(box.n, box.boxL, alpha, kCount, uReal);
}

function foldResult(hIn: u64, box: CrystalBox, res: EwaldResult): u64 {
  let h = mix64(hIn, <u64>box.n);
  h = mix64(h, <u64>res.kCount);
  h = mix64(h, quantize(res.uReal, 1e6));
  h = mix64(h, quantize(res.uRecip, 1e6));
  h = mix64(h, quantize(res.uSelf, 1e6));
  h = mix64(h, quantize(res.uSurf, 1e6));
  h = mix64(h, quantize(res.uTotal, 1e6));

  let fxSum: f64 = 0.0;
  let fySum: f64 = 0.0;
  let fzSum: f64 = 0.0;
  let fNorm2: f64 = 0.0;
  for (let i: i32 = 0; i < box.n; i++) {
    const fx = loadF64(FRC_X_PTR, i);
    const fy = loadF64(FRC_Y_PTR, i);
    const fz = loadF64(FRC_Z_PTR, i);
    fxSum += fx;
    fySum += fy;
    fzSum += fz;
    fNorm2 += fx * fx + fy * fy + fz * fz;
    if ((i & 7) == 0) {
      h = mix64(h, quantize(fx, 1e5));
      h = mix64(h, quantize(fy, 1e5));
      h = mix64(h, quantize(fz, 1e5));
    }
  }
  h = mix64(h, quantize(fNorm2, 1e5));
  h = mix64(h, quantize(Math.abs(fxSum) + Math.abs(fySum) + Math.abs(fzSum), 1e7));
  return h;
}

export function benchmark(): u64 {
  let h: u64 = 0xCBF29CE484222325;

  // 1. NaCl 3x3x3 supercell (216 ions), verify Madelung constant M ~ 1.74756459
  //    AND Ewald splitting invariance across two alpha values (0.42 vs 0.48)
  const nacl1 = buildNaClCrystal(3, 5.64, 0.0, 1);
  const rNaclA = solveEwald(nacl1, 0.42, 8.4, 9);
  const madelungNaCl = (-2.0 * rNaclA.uTotal * nacl1.nearestDist) / <f64>nacl1.n;
  if (Math.abs(madelungNaCl - 1.74756459) > 1e-4) {
    unreachable();
  }
  h = foldResult(h, nacl1, rNaclA);
  h = mix64(h, quantize(madelungNaCl, 1e8));

  const rNaclB = solveEwald(nacl1, 0.48, 8.4, 10);
  if (Math.abs(rNaclA.uTotal - rNaclB.uTotal) > 1e-3) {
    unreachable();
  }
  h = foldResult(h, nacl1, rNaclB);

  // 2. CsCl 4x4x4 supercell (128 ions), verify Madelung constant M ~ 1.76267477
  const cscl = buildCsClCrystal(4, 4.12);
  const rCscl = solveEwald(cscl, 0.42, 8.2, 9);
  const madelungCsCl = (-2.0 * rCscl.uTotal * cscl.nearestDist) / <f64>cscl.n;
  if (Math.abs(madelungCsCl - 1.76267477) > 1e-4) {
    unreachable();
  }
  h = foldResult(h, cscl, rCscl);
  h = mix64(h, quantize(madelungCsCl, 1e8));

  // 3. CaF2 fluorite 3x3x3 supercell (324 ions, +2 / -1 charges)
  const caf2 = buildCaF2Crystal(3, 5.46);
  const rCaf2 = solveEwald(caf2, 0.36, 8.0, 7);
  h = foldResult(h, caf2, rCaf2);

  // 4. Thermally perturbed 4x4x4 NaCl molten-salt (512 ions, strong non-zero forces)
  const molten = buildNaClCrystal(4, 5.8, 0.42, 0x9E3779B97F4A7C15);
  const rMolten = solveEwald(molten, 0.30, 9.5, 7);
  h = foldResult(h, molten, rMolten);

  return h;
}
