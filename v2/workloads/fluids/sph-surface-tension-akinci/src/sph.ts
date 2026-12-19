import {
  PI_F32,
  cubicSplineW,
  cubicSplineGradFactor,
  akinciCohesionC,
  integrateSimdF32,
  sumEnergyAndNormalsSimd,
} from "./kernels";

export const MAX_PARTICLES: i32 = 384;
const GRID_DIM: i32 = 16;
const TOTAL_CELLS: i32 = GRID_DIM * GRID_DIM * GRID_DIM;

// Structure-of-Arrays particle buffers (aligned & bulk-zeroed)
export const posX = new StaticArray<f32>(MAX_PARTICLES);
export const posY = new StaticArray<f32>(MAX_PARTICLES);
export const posZ = new StaticArray<f32>(MAX_PARTICLES);
export const velX = new StaticArray<f32>(MAX_PARTICLES);
export const velY = new StaticArray<f32>(MAX_PARTICLES);
export const velZ = new StaticArray<f32>(MAX_PARTICLES);
export const accX = new StaticArray<f32>(MAX_PARTICLES);
export const accY = new StaticArray<f32>(MAX_PARTICLES);
export const accZ = new StaticArray<f32>(MAX_PARTICLES);
export const normX = new StaticArray<f32>(MAX_PARTICLES);
export const normY = new StaticArray<f32>(MAX_PARTICLES);
export const normZ = new StaticArray<f32>(MAX_PARTICLES);
export const density = new StaticArray<f32>(MAX_PARTICLES);
export const pressure = new StaticArray<f32>(MAX_PARTICLES);

const cellStart = new StaticArray<i32>(TOTAL_CELLS);
const cellCount = new StaticArray<i32>(TOTAL_CELLS);
const cellEnd = new StaticArray<i32>(TOTAL_CELLS);
const partCell = new StaticArray<i32>(MAX_PARTICLES);
const sortedId = new StaticArray<i32>(MAX_PARTICLES);

export class SphSurfaceParams {
  numParticles: i32 = 0;
  spacing: f32 = 0.035;
  h: f32 = 0.07;
  invH: f32 = 1.0 / 0.07;
  sigma3d: f32 = 0.0;
  gradNorm: f32 = 0.0;
  cohesionNorm: f32 = 0.0;
  h6Over64: f32 = 0.0;
  restDens: f32 = 1000.0;
  mass: f32 = 0.0;
  stiffnessB: f32 = 0.0;
  gammaST: f32 = 1.35; // surface tension coefficient
  viscosity: f32 = 0.06;
  gravityY: f32 = 0.0;
  dt: f32 = 0.0012;
  originX: f32 = -0.3;
  originY: f32 = -0.3;
  originZ: f32 = -0.3;
  boxHalf: f32 = 0.28;
  hasFloor: bool = false;

  initConstants(spacing: f32, gammaST: f32, gravityY: f32, hasFloor: bool): void {
    this.spacing = spacing;
    this.h = spacing * 2.1;
    this.invH = 1.0 / this.h;
    const h3 = this.h * this.h * this.h;
    const h4 = h3 * this.h;
    const h6 = h3 * h3;
    const h9 = h6 * h3;
    this.sigma3d = 8.0 / (PI_F32 * h3);
    this.gradNorm = -48.0 / (PI_F32 * h4);
    this.cohesionNorm = 32.0 / (PI_F32 * h9);
    this.h6Over64 = h6 / 64.0;
    this.restDens = 1000.0;
    this.mass = this.restDens * spacing * spacing * spacing;
    const c0: f32 = 18.0;
    this.stiffnessB = (this.restDens * c0 * c0) / 7.0;
    this.gammaST = gammaST;
    this.gravityY = gravityY;
    this.hasFloor = hasFloor;
  }
}

export const sim = new SphSurfaceParams();

export function clearArrays(): void {
  const fBytes = <usize>(MAX_PARTICLES << 2);
  memory.fill(changetype<usize>(posX), 0, fBytes);
  memory.fill(changetype<usize>(posY), 0, fBytes);
  memory.fill(changetype<usize>(posZ), 0, fBytes);
  memory.fill(changetype<usize>(velX), 0, fBytes);
  memory.fill(changetype<usize>(velY), 0, fBytes);
  memory.fill(changetype<usize>(velZ), 0, fBytes);
  memory.fill(changetype<usize>(accX), 0, fBytes);
  memory.fill(changetype<usize>(accY), 0, fBytes);
  memory.fill(changetype<usize>(accZ), 0, fBytes);
  memory.fill(changetype<usize>(normX), 0, fBytes);
  memory.fill(changetype<usize>(normY), 0, fBytes);
  memory.fill(changetype<usize>(normZ), 0, fBytes);
  memory.fill(changetype<usize>(density), 0, fBytes);
  memory.fill(changetype<usize>(pressure), 0, fBytes);
}

// Scenario 1: Two off-center colliding liquid droplets in microgravity (coalescence & pinching)
export function setupDropletCollision(): void {
  clearArrays();
  const sp: f32 = 0.032;
  sim.initConstants(sp, 1.45, 0.0, false);
  sim.originX = -0.35;
  sim.originY = -0.35;
  sim.originZ = -0.35;
  sim.boxHalf = 0.34;
  sim.dt = 0.0012;

  let n: i32 = 0;
  const rDrop: f32 = 0.082;
  const r2Max = rDrop * rDrop;

  // Left droplet moving +X/+Y, right droplet moving -X/-Y
  for (let d: i32 = 0; d < 2; d++) {
    const cx: f32 = d == 0 ? -0.105 : 0.105;
    const cy: f32 = d == 0 ? 0.022 : -0.022;
    const vx: f32 = d == 0 ? 0.85 : -0.85;
    const vy: f32 = d == 0 ? -0.12 : 0.12;
    for (let ix: i32 = -3; ix <= 3; ix++) {
      for (let iy: i32 = -3; iy <= 3; iy++) {
        for (let iz: i32 = -3; iz <= 3; iz++) {
          const dx = <f32>ix * sp;
          const dy = <f32>iy * sp;
          const dz = <f32>iz * sp;
          if (dx * dx + dy * dy + dz * dz <= r2Max && n < MAX_PARTICLES) {
            unchecked((posX[n] = cx + dx));
            unchecked((posY[n] = cy + dy));
            unchecked((posZ[n] = dz));
            unchecked((velX[n] = vx));
            unchecked((velY[n] = vy));
            unchecked((velZ[n] = 0.0));
            n++;
          }
        }
      }
    }
  }
  sim.numParticles = n;
}

// Scenario 2: Crown splash (falling droplet impacting a shallow liquid sheet)
export function setupCrownSplash(): void {
  clearArrays();
  const sp: f32 = 0.032;
  sim.initConstants(sp, 1.15, -9.81, true);
  sim.originX = -0.32;
  sim.originY = -0.08;
  sim.originZ = -0.32;
  sim.boxHalf = 0.25;
  sim.dt = 0.0011;

  let n: i32 = 0;
  // Shallow liquid film: 9 x 2 x 9 = 162 particles
  for (let ix: i32 = -4; ix <= 4; ix++) {
    for (let iy: i32 = 0; iy < 2; iy++) {
      for (let iz: i32 = -4; iz <= 4; iz++) {
        if (n < MAX_PARTICLES) {
          unchecked((posX[n] = <f32>ix * sp));
          unchecked((posY[n] = <f32>iy * sp + 0.016));
          unchecked((posZ[n] = <f32>iz * sp));
          n++;
        }
      }
    }
  }

  // Impactor droplet above film
  const rDrop: f32 = 0.072;
  const r2Max = rDrop * rDrop;
  for (let ix: i32 = -2; ix <= 2; ix++) {
    for (let iy: i32 = -2; iy <= 2; iy++) {
      for (let iz: i32 = -2; iz <= 2; iz++) {
        const dx = <f32>ix * sp;
        const dy = <f32>iy * sp;
        const dz = <f32>iz * sp;
        if (dx * dx + dy * dy + dz * dz <= r2Max && n < MAX_PARTICLES) {
          unchecked((posX[n] = dx));
          unchecked((posY[n] = 0.165 + dy));
          unchecked((posZ[n] = dz));
          unchecked((velY[n] = -2.4));
          n++;
        }
      }
    }
  }
  sim.numParticles = n;
}

@inline
function clampCoord(v: i32): i32 {
  if (v < 0) return 0;
  if (v >= GRID_DIM) return GRID_DIM - 1;
  return v;
}

@inline
function cellIndex(cx: i32, cy: i32, cz: i32): i32 {
  return (cz * GRID_DIM + cy) * GRID_DIM + cx;
}

function buildHashGrid(): void {
  memory.fill(changetype<usize>(cellCount), 0, <usize>(TOTAL_CELLS << 2));
  const invH = sim.invH;
  const ox = sim.originX;
  const oy = sim.originY;
  const oz = sim.originZ;
  const n = sim.numParticles;

  for (let i: i32 = 0; i < n; i++) {
    const cx = clampCoord(<i32>Mathf.floor((unchecked(posX[i]) - ox) * invH));
    const cy = clampCoord(<i32>Mathf.floor((unchecked(posY[i]) - oy) * invH));
    const cz = clampCoord(<i32>Mathf.floor((unchecked(posZ[i]) - oz) * invH));
    const cid = cellIndex(cx, cy, cz);
    unchecked((partCell[i] = cid));
    unchecked((cellCount[cid] = cellCount[cid] + 1));
  }

  let offset: i32 = 0;
  for (let c: i32 = 0; c < TOTAL_CELLS; c++) {
    unchecked((cellStart[c] = offset));
    unchecked((cellEnd[c] = offset));
    offset += unchecked(cellCount[c]);
  }

  for (let i: i32 = 0; i < n; i++) {
    const cid = unchecked(partCell[i]);
    const slot = unchecked(cellEnd[cid]);
    unchecked((sortedId[slot] = i));
    unchecked((cellEnd[cid] = slot + 1));
  }
}

export function stepSurfaceTensionSPH(): f64 {
  buildHashGrid();

  const n = sim.numParticles;
  const h = sim.h;
  const h2 = h * h;
  const invH = sim.invH;
  const sigma3d = sim.sigma3d;
  const gradNorm = sim.gradNorm;
  const cohesionNorm = sim.cohesionNorm;
  const h6Over64 = sim.h6Over64;
  const mass = sim.mass;
  const rho0 = sim.restDens;
  const ox = sim.originX;
  const oy = sim.originY;
  const oz = sim.originZ;

  // Pass 1: Density & Tait EOS pressure
  for (let i: i32 = 0; i < n; i++) {
    const px = unchecked(posX[i]);
    const py = unchecked(posY[i]);
    const pz = unchecked(posZ[i]);
    const cx = clampCoord(<i32>Mathf.floor((px - ox) * invH));
    const cy = clampCoord(<i32>Mathf.floor((py - oy) * invH));
    const cz = clampCoord(<i32>Mathf.floor((pz - oz) * invH));

    let rho: f32 = 0.0;
    for (let dz: i32 = -1; dz <= 1; dz++) {
      const nz = cz + dz;
      if (nz < 0 || nz >= GRID_DIM) continue;
      for (let dy: i32 = -1; dy <= 1; dy++) {
        const ny = cy + dy;
        if (ny < 0 || ny >= GRID_DIM) continue;
        for (let dx: i32 = -1; dx <= 1; dx++) {
          const nx = cx + dx;
          if (nx < 0 || nx >= GRID_DIM) continue;
          const cid = cellIndex(nx, ny, nz);
          const s = unchecked(cellStart[cid]);
          const e = unchecked(cellEnd[cid]);
          for (let k: i32 = s; k < e; k++) {
            const j = unchecked(sortedId[k]);
            const rx = px - unchecked(posX[j]);
            const ry = py - unchecked(posY[j]);
            const rz = pz - unchecked(posZ[j]);
            const r2 = rx * rx + ry * ry + rz * rz;
            if (r2 < h2) {
              rho += mass * cubicSplineW(Mathf.sqrt(r2), invH, sigma3d);
            }
          }
        }
      }
    }

    if (rho < rho0 * 0.35) rho = rho0 * 0.35;
    unchecked((density[i] = rho));
    const ratio = rho / rho0;
    const r2 = ratio * ratio;
    const r7 = r2 * r2 * r2 * ratio;
    let p = sim.stiffnessB * (r7 - 1.0);
    if (p < 0.0) p = 0.0;
    unchecked((pressure[i] = p));
  }

  // Pass 2: Akinci color-field surface normals: n_i = h * sum_j (m_j / rho_j) * gradW_ij
  for (let i: i32 = 0; i < n; i++) {
    const px = unchecked(posX[i]);
    const py = unchecked(posY[i]);
    const pz = unchecked(posZ[i]);
    const cx = clampCoord(<i32>Mathf.floor((px - ox) * invH));
    const cy = clampCoord(<i32>Mathf.floor((py - oy) * invH));
    const cz = clampCoord(<i32>Mathf.floor((pz - oz) * invH));

    let nrx: f32 = 0.0;
    let nry: f32 = 0.0;
    let nrz: f32 = 0.0;

    for (let dz: i32 = -1; dz <= 1; dz++) {
      const nz = cz + dz;
      if (nz < 0 || nz >= GRID_DIM) continue;
      for (let dy: i32 = -1; dy <= 1; dy++) {
        const ny = cy + dy;
        if (ny < 0 || ny >= GRID_DIM) continue;
        for (let dx: i32 = -1; dx <= 1; dx++) {
          const nx = cx + dx;
          if (nx < 0 || nx >= GRID_DIM) continue;
          const cid = cellIndex(nx, ny, nz);
          const s = unchecked(cellStart[cid]);
          const e = unchecked(cellEnd[cid]);
          for (let k: i32 = s; k < e; k++) {
            const j = unchecked(sortedId[k]);
            if (j == i) continue;
            const rx = px - unchecked(posX[j]);
            const ry = py - unchecked(posY[j]);
            const rz = pz - unchecked(posZ[j]);
            const r2 = rx * rx + ry * ry + rz * rz;
            if (r2 < h2 && r2 > 1.0e-14) {
              const r = Mathf.sqrt(r2);
              const gf = cubicSplineGradFactor(r, invH, gradNorm);
              const vol = mass / unchecked(density[j]);
              nrx += vol * gf * rx;
              nry += vol * gf * ry;
              nrz += vol * gf * rz;
            }
          }
        }
      }
    }
    unchecked((normX[i] = h * nrx));
    unchecked((normY[i] = h * nry));
    unchecked((normZ[i] = h * nrz));
  }

  // Pass 3: Pressure + Artificial Viscosity + Akinci Cohesion & Curvature Surface Tension Forces
  const cs: f32 = 18.0;
  const gammaST = sim.gammaST;
  const invMass: f32 = 1.0 / mass;

  for (let i: i32 = 0; i < n; i++) {
    const px = unchecked(posX[i]);
    const py = unchecked(posY[i]);
    const pz = unchecked(posZ[i]);
    const vx = unchecked(velX[i]);
    const vy = unchecked(velY[i]);
    const vz = unchecked(velZ[i]);
    const rhoi = unchecked(density[i]);
    const piOverRho2 = unchecked(pressure[i]) / (rhoi * rhoi);
    const nxi = unchecked(normX[i]);
    const nyi = unchecked(normY[i]);
    const nzi = unchecked(normZ[i]);

    const cx = clampCoord(<i32>Mathf.floor((px - ox) * invH));
    const cy = clampCoord(<i32>Mathf.floor((py - oy) * invH));
    const cz = clampCoord(<i32>Mathf.floor((pz - oz) * invH));

    let fx: f32 = 0.0;
    let fy: f32 = mass * sim.gravityY;
    let fz: f32 = 0.0;

    for (let dz: i32 = -1; dz <= 1; dz++) {
      const nz = cz + dz;
      if (nz < 0 || nz >= GRID_DIM) continue;
      for (let dy: i32 = -1; dy <= 1; dy++) {
        const ny = cy + dy;
        if (ny < 0 || ny >= GRID_DIM) continue;
        for (let dx: i32 = -1; dx <= 1; dx++) {
          const nx = cx + dx;
          if (nx < 0 || nx >= GRID_DIM) continue;
          const cid = cellIndex(nx, ny, nz);
          const s = unchecked(cellStart[cid]);
          const e = unchecked(cellEnd[cid]);
          for (let k: i32 = s; k < e; k++) {
            const j = unchecked(sortedId[k]);
            if (j == i) continue;
            const rx = px - unchecked(posX[j]);
            const ry = py - unchecked(posY[j]);
            const rz = pz - unchecked(posZ[j]);
            const r2 = rx * rx + ry * ry + rz * rz;
            if (r2 >= h2 || r2 <= 1.0e-14) continue;

            const r = Mathf.sqrt(r2);
            const rhoj = unchecked(density[j]);
            const gf = cubicSplineGradFactor(r, invH, gradNorm);

            // Pressure force
            const pressTerm = piOverRho2 + unchecked(pressure[j]) / (rhoj * rhoj);
            const fp = -mass * mass * pressTerm * gf;
            fx += fp * rx;
            fy += fp * ry;
            fz += fp * rz;

            // Artificial viscosity
            const dvx = vx - unchecked(velX[j]);
            const dvy = vy - unchecked(velY[j]);
            const dvz = vz - unchecked(velZ[j]);
            const vDotX = dvx * rx + dvy * ry + dvz * rz;
            if (vDotX < 0.0) {
              const mu = (h * vDotX) / (r2 + 0.01 * h2);
              const piVisc = (-sim.viscosity * cs * mu) / (0.5 * (rhoi + rhoj));
              const fv = -mass * mass * piVisc * gf;
              fx += fv * rx;
              fy += fv * ry;
              fz += fv * rz;
            }

            // Akinci surface tension: symmetric Kij * (F_cohesion + F_curvature)
            const kij: f32 = (<f32>2.0 * rho0) / (rhoi + rhoj);
            const cVal = akinciCohesionC(r, h, h6Over64, cohesionNorm);
            const cohScale = (-gammaST * mass * mass * cVal) / r;
            const fCohX = cohScale * rx;
            const fCohY = cohScale * ry;
            const fCohZ = cohScale * rz;

            const curvScale = -gammaST * mass;
            const fCurvX = curvScale * (nxi - unchecked(normX[j]));
            const fCurvY = curvScale * (nyi - unchecked(normY[j]));
            const fCurvZ = curvScale * (nzi - unchecked(normZ[j]));

            fx += kij * (fCohX + fCurvX);
            fy += kij * (fCohY + fCurvY);
            fz += kij * (fCohZ + fCurvZ);
          }
        }
      }
    }

    unchecked((accX[i] = fx * invMass));
    unchecked((accY[i] = fy * invMass));
    unchecked((accZ[i] = fz * invMass));
  }

  // Pass 4: SIMD128 velocity & position integration
  const dt = sim.dt;
  integrateSimdF32(changetype<usize>(posX), changetype<usize>(velX), changetype<usize>(accX), n, dt);
  integrateSimdF32(changetype<usize>(posY), changetype<usize>(velY), changetype<usize>(accY), n, dt);
  integrateSimdF32(changetype<usize>(posZ), changetype<usize>(velZ), changetype<usize>(accZ), n, dt);

  // Soft containment walls for crown splash tank
  if (sim.hasFloor) {
    const bh = sim.boxHalf;
    for (let i: i32 = 0; i < n; i++) {
      if (unchecked(posY[i]) < 0.0) {
        unchecked((posY[i] = 0.0));
        if (unchecked(velY[i]) < 0.0) unchecked((velY[i] = -0.35 * unchecked(velY[i])));
      }
      if (unchecked(posX[i]) < -bh) {
        unchecked((posX[i] = -bh));
        if (unchecked(velX[i]) < 0.0) unchecked((velX[i] = -0.4 * unchecked(velX[i])));
      } else if (unchecked(posX[i]) > bh) {
        unchecked((posX[i] = bh));
        if (unchecked(velX[i]) > 0.0) unchecked((velX[i] = -0.4 * unchecked(velX[i])));
      }
      if (unchecked(posZ[i]) < -bh) {
        unchecked((posZ[i] = -bh));
        if (unchecked(velZ[i]) < 0.0) unchecked((velZ[i] = -0.4 * unchecked(velZ[i])));
      } else if (unchecked(posZ[i]) > bh) {
        unchecked((posZ[i] = bh));
        if (unchecked(velZ[i]) > 0.0) unchecked((velZ[i] = -0.4 * unchecked(velZ[i])));
      }
    }
  }

  return sumEnergyAndNormalsSimd(
    changetype<usize>(velX),
    changetype<usize>(velY),
    changetype<usize>(velZ),
    changetype<usize>(normX),
    changetype<usize>(normY),
    changetype<usize>(normZ),
    n
  );
}
