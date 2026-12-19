export const MAX_NODES: i32 = 64;
export const MAX_DOFS: i32 = MAX_NODES * 3;
export const MAX_MEMBERS: i32 = 256;
export const MAX_BW: i32 = 24;
export const BAND_STRIDE: i32 = MAX_BW + 1;

// Nodal coordinates, external force vector, fixed DOF mask (0 or 1), solved displacement vector
export const nodeX = new StaticArray<f64>(MAX_NODES);
export const nodeY = new StaticArray<f64>(MAX_NODES);
export const nodeZ = new StaticArray<f64>(MAX_NODES);

export const forceVec = new StaticArray<f64>(MAX_DOFS);
export const fixedMask = new StaticArray<u8>(MAX_DOFS);
export const dispVec = new StaticArray<f64>(MAX_DOFS);
export const tmpVec = new StaticArray<f64>(MAX_DOFS);
export const residVec = new StaticArray<f64>(MAX_DOFS);

// Member connectivity and material/section properties
export const memNodeA = new StaticArray<i32>(MAX_MEMBERS);
export const memNodeB = new StaticArray<i32>(MAX_MEMBERS);
export const memArea = new StaticArray<f64>(MAX_MEMBERS);
export const memYoungs = new StaticArray<f64>(MAX_MEMBERS);
export const memAxialForce = new StaticArray<f64>(MAX_MEMBERS);
export const memAxialStress = new StaticArray<f64>(MAX_MEMBERS);

// Symmetric banded lower-triangular global stiffness matrix K and Cholesky factor L
// Entry (row i, col j) with 0 <= i - j <= bw is stored at i * BAND_STRIDE + (i - j)
export const bandK = new StaticArray<f64>(MAX_DOFS * BAND_STRIDE);

export class TrussProblem {
  nodeCount: i32 = 0;
  memberCount: i32 = 0;
  bandwidth: i32 = 0;
}

export const gProblem = new TrussProblem();

export function resetProblem(): void {
  gProblem.nodeCount = 0;
  gProblem.memberCount = 0;
  gProblem.bandwidth = 0;
  for (let i: i32 = 0; i < MAX_DOFS; i++) {
    unchecked((forceVec[i] = 0.0));
    unchecked((fixedMask[i] = 0));
    unchecked((dispVec[i] = 0.0));
    unchecked((tmpVec[i] = 0.0));
    unchecked((residVec[i] = 0.0));
  }
  const totalBand = MAX_DOFS * BAND_STRIDE;
  for (let i: i32 = 0; i < totalBand; i++) {
    unchecked((bandK[i] = 0.0));
  }
}

export function addNode(x: f64, y: f64, z: f64): i32 {
  const idx = gProblem.nodeCount;
  unchecked((nodeX[idx] = x));
  unchecked((nodeY[idx] = y));
  unchecked((nodeZ[idx] = z));
  gProblem.nodeCount = idx + 1;
  return idx;
}

export function fixDof(nodeIdx: i32, axis: i32): void {
  unchecked((fixedMask[nodeIdx * 3 + axis] = 1));
}

export function fixNodeAll(nodeIdx: i32): void {
  const base = nodeIdx * 3;
  unchecked((fixedMask[base] = 1));
  unchecked((fixedMask[base + 1] = 1));
  unchecked((fixedMask[base + 2] = 1));
}

export function addLoad(nodeIdx: i32, fx: f64, fy: f64, fz: f64): void {
  const base = nodeIdx * 3;
  unchecked((forceVec[base] += fx));
  unchecked((forceVec[base + 1] += fy));
  unchecked((forceVec[base + 2] += fz));
}

export function addMember(a: i32, b: i32, area: f64, youngs: f64): i32 {
  const idx = gProblem.memberCount;
  unchecked((memNodeA[idx] = a));
  unchecked((memNodeB[idx] = b));
  unchecked((memArea[idx] = area));
  unchecked((memYoungs[idx] = youngs));
  gProblem.memberCount = idx + 1;
  return idx;
}

@inline
function bandAdd(row: i32, col: i32, val: f64): void {
  if (row >= col) {
    const diff = row - col;
    if (diff <= MAX_BW) {
      const idx = row * BAND_STRIDE + diff;
      unchecked((bandK[idx] = bandK[idx] + val));
    }
  }
}

export function assembleGlobalStiffness(): bool {
  const nNodes = gProblem.nodeCount;
  const nMembers = gProblem.memberCount;
  const ndof = nNodes * 3;

  // Determine exact half-bandwidth from member node connectivity
  let maxBw: i32 = 2;
  for (let m: i32 = 0; m < nMembers; m++) {
    const a = unchecked(memNodeA[m]);
    const b = unchecked(memNodeB[m]);
    const lo = a < b ? a : b;
    const hi = a > b ? a : b;
    const diff = (hi * 3 + 2) - (lo * 3);
    if (diff > maxBw) maxBw = diff;
  }
  if (maxBw > MAX_BW) return false;
  gProblem.bandwidth = maxBw;

  // Zero active banded matrix entries
  const activeEntries = ndof * BAND_STRIDE;
  for (let i: i32 = 0; i < activeEntries; i++) {
    unchecked((bandK[i] = 0.0));
  }

  // Assemble each 3D bar element stiffness k_e = (EA/L) * [n n^T, -n n^T; -n n^T, n n^T]
  for (let m: i32 = 0; m < nMembers; m++) {
    const a = unchecked(memNodeA[m]);
    const b = unchecked(memNodeB[m]);
    const dx = unchecked(nodeX[b]) - unchecked(nodeX[a]);
    const dy = unchecked(nodeY[b]) - unchecked(nodeY[a]);
    const dz = unchecked(nodeZ[b]) - unchecked(nodeZ[a]);
    const L = Math.sqrt(dx * dx + dy * dy + dz * dz);
    if (L < 1e-12) return false;

    const invL = 1.0 / L;
    const nx = dx * invL;
    const ny = dy * invL;
    const nz = dz * invL;
    const k = (unchecked(memYoungs[m]) * unchecked(memArea[m])) * invL;

    const b00 = k * nx * nx;
    const b01 = k * nx * ny;
    const b02 = k * nx * nz;
    const b11 = k * ny * ny;
    const b12 = k * ny * nz;
    const b22 = k * nz * nz;

    const da = a * 3;
    const db = b * 3;

    // Diagonal 3x3 block for node a
    bandAdd(da + 0, da + 0, b00);
    bandAdd(da + 1, da + 0, b01);
    bandAdd(da + 1, da + 1, b11);
    bandAdd(da + 2, da + 0, b02);
    bandAdd(da + 2, da + 1, b12);
    bandAdd(da + 2, da + 2, b22);

    // Diagonal 3x3 block for node b
    bandAdd(db + 0, db + 0, b00);
    bandAdd(db + 1, db + 0, b01);
    bandAdd(db + 1, db + 1, b11);
    bandAdd(db + 2, db + 0, b02);
    bandAdd(db + 2, db + 1, b12);
    bandAdd(db + 2, db + 2, b22);

    // Off-diagonal -B block (lower triangle: place at (hi_dof, lo_dof))
    const hi = da > db ? da : db;
    const lo = da < db ? da : db;
    bandAdd(hi + 0, lo + 0, -b00);
    bandAdd(hi + 0, lo + 1, -b01);
    bandAdd(hi + 0, lo + 2, -b02);
    bandAdd(hi + 1, lo + 0, -b01);
    bandAdd(hi + 1, lo + 1, -b11);
    bandAdd(hi + 1, lo + 2, -b12);
    bandAdd(hi + 2, lo + 0, -b02);
    bandAdd(hi + 2, lo + 1, -b12);
    bandAdd(hi + 2, lo + 2, -b22);
  }

  // Apply homogeneous Dirichlet BCs via symmetric row/col elimination
  for (let d: i32 = 0; d < ndof; d++) {
    if (unchecked(fixedMask[d]) == 0) continue;

    const cStart = d - maxBw > 0 ? d - maxBw : 0;
    for (let c: i32 = cStart; c < d; c++) {
      unchecked((bandK[d * BAND_STRIDE + (d - c)] = 0.0));
    }

    const rEnd = d + maxBw < ndof - 1 ? d + maxBw : ndof - 1;
    for (let r: i32 = d + 1; r <= rEnd; r++) {
      unchecked((bandK[r * BAND_STRIDE + (r - d)] = 0.0));
    }

    const diag = unchecked(bandK[d * BAND_STRIDE]);
    if (diag <= 0.0) {
      unchecked((bandK[d * BAND_STRIDE] = 1.0));
    }
    unchecked((forceVec[d] = 0.0));
  }

  return true;
}

export function postprocessMembers(): f64 {
  const ndof = gProblem.nodeCount * 3;
  const nMembers = gProblem.memberCount;

  for (let i: i32 = 0; i < ndof; i++) {
    unchecked((residVec[i] = forceVec[i]));
  }

  let strainEnergy: f64 = 0.0;
  for (let m: i32 = 0; m < nMembers; m++) {
    const a = unchecked(memNodeA[m]);
    const b = unchecked(memNodeB[m]);
    const dx = unchecked(nodeX[b]) - unchecked(nodeX[a]);
    const dy = unchecked(nodeY[b]) - unchecked(nodeY[a]);
    const dz = unchecked(nodeZ[b]) - unchecked(nodeZ[a]);
    const L = Math.sqrt(dx * dx + dy * dy + dz * dz);
    const invL = 1.0 / L;
    const nx = dx * invL;
    const ny = dy * invL;
    const nz = dz * invL;

    const da = a * 3;
    const db = b * 3;
    const du = unchecked(dispVec[db + 0]) - unchecked(dispVec[da + 0]);
    const dv = unchecked(dispVec[db + 1]) - unchecked(dispVec[da + 1]);
    const dw = unchecked(dispVec[db + 2]) - unchecked(dispVec[da + 2]);

    const delta = nx * du + ny * dv + nz * dw;
    const area = unchecked(memArea[m]);
    const E = unchecked(memYoungs[m]);
    const axial = (E * area * invL) * delta; // >0 tension, <0 compression

    unchecked((memAxialForce[m] = axial));
    unchecked((memAxialStress[m] = axial / area));
    strainEnergy += 0.5 * axial * delta;

    // Subtract internal member force from nodal equilibrium residual:
    // Node a feels +axial * n, Node b feels -axial * n -> residual = F_ext - K*u
    // Wait: internal restoring force exerted BY member ON node a is +axial * n, so K_row_a * u = -axial * n
    const fx = axial * nx;
    const fy = axial * ny;
    const fz = axial * nz;
    unchecked((residVec[da + 0] += fx));
    unchecked((residVec[da + 1] += fy));
    unchecked((residVec[da + 2] += fz));
    unchecked((residVec[db + 0] -= fx));
    unchecked((residVec[db + 1] -= fy));
    unchecked((residVec[db + 2] -= fz));
  }

  return strainEnergy;
}

export function maxFreeEquilibriumResidual(): f64 {
  const ndof = gProblem.nodeCount * 3;
  let maxRes: f64 = 0.0;
  for (let i: i32 = 0; i < ndof; i++) {
    if (unchecked(fixedMask[i]) != 0) continue;
    const r = unchecked(residVec[i]);
    const ar = r < 0.0 ? -r : r;
    if (ar > maxRes) maxRes = ar;
  }
  return maxRes;
}
