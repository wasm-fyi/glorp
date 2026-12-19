import {
  CELL_HEAD_PTR,
  CELL_NEXT_PTR,
  CHARGE_PTR,
  FRC_X_PTR,
  FRC_Y_PTR,
  FRC_Z_PTR,
  POS_X_PTR,
  POS_Y_PTR,
  POS_Z_PTR,
  addF64,
  loadF64,
  loadI32,
  storeF64,
  storeI32,
} from "./arena";

const INV_SQRT_PI: f64 = 0.5641895835477563;

/**
 * High-precision erfc(x) for x >= 0 via Abramowitz & Stegun 7.1.26 (~1.5e-7 accuracy).
 */
@inline
function erfcApprox(x: f64): f64 {
  const t = 1.0 / (1.0 + 0.3275911 * x);
  const poly =
    t *
    (0.254829592 +
      t *
        (-0.284496736 +
          t * (1.421413741 + t * (-1.453152027 + t * 1.061405429))));
  return poly * Math.exp(-(x * x));
}

@inline
function wrapPeriodic(x: f64, boxL: f64): f64 {
  let w = x - boxL * Math.floor(x / boxL);
  if (w >= boxL) w -= boxL;
  if (w < 0.0) w += boxL;
  return w;
}

@inline
function minImage(d: f64, boxL: f64): f64 {
  return d - boxL * Math.round(d / boxL);
}

/**
 * Computes real-space Ewald electrostatic energy & pairwise forces using a 3D cell-linked
 * cutoff neighbor list (including periodic images when rc > L/2 if needed, or exact cell scan).
 */
export function computeRealSpaceEwald(
  n: i32,
  boxL: f64,
  alpha: f64,
  rCut: f64
): f64 {
  let nCells = <i32>Math.floor(boxL / rCut);
  if (nCells < 1) nCells = 1;
  if (nCells > 9) nCells = 9;
  const totalCells = nCells * nCells * nCells;

  for (let c: i32 = 0; c < totalCells; c++) {
    storeI32(CELL_HEAD_PTR, c, -1);
  }

  const invCell = <f64>nCells / boxL;
  for (let i: i32 = 0; i < n; i++) {
    const x = wrapPeriodic(loadF64(POS_X_PTR, i), boxL);
    const y = wrapPeriodic(loadF64(POS_Y_PTR, i), boxL);
    const z = wrapPeriodic(loadF64(POS_Z_PTR, i), boxL);
    storeF64(POS_X_PTR, i, x);
    storeF64(POS_Y_PTR, i, y);
    storeF64(POS_Z_PTR, i, z);

    let cx = <i32>Math.floor(x * invCell);
    let cy = <i32>Math.floor(y * invCell);
    let cz = <i32>Math.floor(z * invCell);
    if (cx >= nCells) cx = nCells - 1;
    if (cy >= nCells) cy = nCells - 1;
    if (cz >= nCells) cz = nCells - 1;
    const cid = (cx * nCells + cy) * nCells + cz;
    storeI32(CELL_NEXT_PTR, i, loadI32(CELL_HEAD_PTR, cid));
    storeI32(CELL_HEAD_PTR, cid, i);
  }

  const rCut2 = rCut * rCut;
  let uReal: f64 = 0.0;

  for (let i: i32 = 0; i < n; i++) {
    const xi = loadF64(POS_X_PTR, i);
    const yi = loadF64(POS_Y_PTR, i);
    const zi = loadF64(POS_Z_PTR, i);
    const qi = loadF64(CHARGE_PTR, i);

    let cx = <i32>Math.floor(xi * invCell);
    let cy = <i32>Math.floor(yi * invCell);
    let cz = <i32>Math.floor(zi * invCell);
    if (cx >= nCells) cx = nCells - 1;
    if (cy >= nCells) cy = nCells - 1;
    if (cz >= nCells) cz = nCells - 1;

    // Scan 27 neighboring cells (handles nCells >= 3 without duplicate cell visits via mod)
    const span: i32 = nCells >= 3 ? 1 : 0;
    const loX: i32 = nCells >= 3 ? -1 : 0;
    const hiX: i32 = nCells >= 3 ? 1 : nCells - 1;

    for (let dxC: i32 = loX; dxC <= hiX; dxC++) {
      const ncx = span == 1 ? ((cx + dxC + nCells) % nCells) : dxC;
      for (let dyC: i32 = loX; dyC <= hiX; dyC++) {
        const ncy = span == 1 ? ((cy + dyC + nCells) % nCells) : dyC;
        for (let dzC: i32 = loX; dzC <= hiX; dzC++) {
          const ncz = span == 1 ? ((cz + dzC + nCells) % nCells) : dzC;
          const ncid = (ncx * nCells + ncy) * nCells + ncz;

          let j = loadI32(CELL_HEAD_PTR, ncid);
          while (j != -1) {
            if (j > i) {
              const dx = minImage(xi - loadF64(POS_X_PTR, j), boxL);
              const dy = minImage(yi - loadF64(POS_Y_PTR, j), boxL);
              const dz = minImage(zi - loadF64(POS_Z_PTR, j), boxL);
              const r2 = dx * dx + dy * dy + dz * dz;
              if (r2 < rCut2 && r2 > 1e-18) {
                const r = Math.sqrt(r2);
                const ar = alpha * r;
                const erfcVal = erfcApprox(ar);
                const qij = qi * loadF64(CHARGE_PTR, j);

                uReal += (qij * erfcVal) / r;

                // Force magnitude / r: qij * (erfc(ar)/r^3 + 2*alpha/sqrt(pi) * exp(-a^2 r^2) / r^2)
                const expVal = Math.exp(-(ar * ar));
                const dU_dr_over_r =
                  qij * (erfcVal / r + 2.0 * alpha * INV_SQRT_PI * expVal) / r2;
                const fx = dU_dr_over_r * dx;
                const fy = dU_dr_over_r * dy;
                const fz = dU_dr_over_r * dz;

                addF64(FRC_X_PTR, i, fx);
                addF64(FRC_Y_PTR, i, fy);
                addF64(FRC_Z_PTR, i, fz);
                addF64(FRC_X_PTR, j, -fx);
                addF64(FRC_Y_PTR, j, -fy);
                addF64(FRC_Z_PTR, j, -fz);
              }
            }
            j = loadI32(CELL_NEXT_PTR, j);
          }
        }
      }
    }
  }

  return uReal;
}
