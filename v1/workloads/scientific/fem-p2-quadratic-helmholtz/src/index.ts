import { assembleHelmholtzSystem, buildCsrPattern } from "./assembly";
import { FNV_OFFSET, fnvMixF64, fnvMixU64 } from "./hash";
import { getF64 } from "./mem";
import { buildCurvedAnnularMesh, numNodes } from "./mesh";
import { initQuadrature, verifyP2Basis } from "./quadrature";
import {
  computeOuterEnergyAndFarField,
  lastIters,
  lastRelResidual,
  solIm,
  solRe,
  solveHelmholtzGMRES,
} from "./solver";

const diagOut: usize = memory.data(3 * 8);

export function benchmark(): u64 {
  initQuadrature();
  if (!verifyP2Basis()) return 0xDEAD0001;

  let hash: u64 = FNV_OFFSET;

  for (let sc: i32 = 0; sc < 3; sc++) {
    const shapeKind: i32 = sc == 2 ? 1 : 0;
    const nr: i32 = 6;
    const nt: i32 = 24;
    const a0: f64 = 1.0;
    const rExt: f64 = sc == 2 ? 3.2 : 3.0;

    if (!buildCurvedAnnularMesh(nr, nt, a0, rExt, shapeKind)) {
      return 0xDEAD0010 | <u64>sc;
    }
    if (!buildCsrPattern()) {
      return 0xDEAD0020 | <u64>sc;
    }

    const kWave: f64 = sc == 0 ? 2.0 : (sc == 1 ? 3.0 : 2.6);
    const thetaInc: f64 = sc == 0 ? 0.0 : (sc == 1 ? 0.6283185307179586 : 0.7);
    const bcType: i32 = sc == 1 ? 1 : 0;

    assembleHelmholtzSystem(kWave, thetaInc, bcType);

    if (!solveHelmholtzGMRES(35, 1e-7)) {
      return 0xDEAD0030 | <u64>sc;
    }
    if (lastRelResidual > 1e-6) {
      return 0xDEAD0040 | <u64>sc;
    }

    hash = fnvMixU64(hash, <u64>lastIters);
    for (let i: i32 = 0; i < numNodes; i++) {
      hash = fnvMixF64(hash, getF64(solRe, i));
      hash = fnvMixF64(hash, getF64(solIm, i));
    }

    for (let m: i32 = 0; m < 12; m++) {
      const thetaObs: f64 = (2.0 * Math.PI * <f64>m) / 12.0;
      computeOuterEnergyAndFarField(kWave, thetaObs, diagOut);
      if (getF64(diagOut, 0) <= 1e-6) {
        return 0xDEAD0050 | <u64>sc;
      }
      hash = fnvMixF64(hash, getF64(diagOut, 0));
      hash = fnvMixF64(hash, getF64(diagOut, 1));
      hash = fnvMixF64(hash, getF64(diagOut, 2));
    }
  }

  return hash;
}
