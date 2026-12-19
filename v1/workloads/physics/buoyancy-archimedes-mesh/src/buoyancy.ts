import {
  dot3,
  rotateVecByQuatX,
  rotateVecByQuatY,
  rotateVecByQuatZ,
} from "./vec3";
import {
  bodyMass,
  bodyPx, bodyPy, bodyPz,
  bodyQx, bodyQy, bodyQz, bodyQw,
  bodyTriCount, bodyVertCount,
  bodyVx, bodyVy, bodyVz,
  bodyWx, bodyWy, bodyWz,
  getLocalCoord, getTriIndex, getWorldCoord,
  integrateBodyState,
  setWorldCoord,
} from "./hull_mesh";

export const FLUID_RHO: f64 = 1025.0;
export const GRAVITY: f64 = 9.80665;

export let resSubmergedVolume: f64 = 0.0;
export let resCobX: f64 = 0.0;
export let resCobY: f64 = 0.0;
export let resCobZ: f64 = 0.0;
export let resForceX: f64 = 0.0;
export let resForceY: f64 = 0.0;
export let resForceZ: f64 = 0.0;
export let resTorqueX: f64 = 0.0;
export let resTorqueY: f64 = 0.0;
export let resTorqueZ: f64 = 0.0;
export let resSubmergedArea: f64 = 0.0;
export let resDragPower: f64 = 0.0;

export function addExternalThrustX(fx: f64): void {
  resForceX += fx;
}

export function transformMeshToWorld(): void {
  const n = bodyVertCount;
  for (let i = 0; i < n; i++) {
    const lx = getLocalCoord(i, 0);
    const ly = getLocalCoord(i, 1);
    const lz = getLocalCoord(i, 2);
    setWorldCoord(i, 0, bodyPx + rotateVecByQuatX(bodyQx, bodyQy, bodyQz, bodyQw, lx, ly, lz));
    setWorldCoord(i, 1, bodyPy + rotateVecByQuatY(bodyQx, bodyQy, bodyQz, bodyQw, lx, ly, lz));
    setWorldCoord(i, 2, bodyPz + rotateVecByQuatZ(bodyQx, bodyQy, bodyQz, bodyQw, lx, ly, lz));
  }
}

function accumulateSubmergedTri(
  ax: f64, ay: f64, az: f64,
  bx: f64, by: f64, bz: f64,
  cx: f64, cy: f64, cz: f64,
  wx0: f64, wy0: f64, wz0: f64,
  fluidVx: f64, fluidVy: f64, fluidVz: f64
): void {
  const rax = ax - wx0, ray = ay - wy0, raz = az - wz0;
  const rbx = bx - wx0, rby = by - wy0, rbz = bz - wz0;
  const rcx = cx - wx0, rcy = cy - wy0, rcz = cz - wz0;

  const abx = bx - ax, aby = by - ay, abz = bz - az;
  const acx = cx - ax, acy = cy - ay, acz = cz - az;
  const nx2 = aby * acz - abz * acy;
  const ny2 = abz * acx - abx * acz;
  const nz2 = abx * acy - aby * acx;

  const area2 = Math.sqrt(nx2 * nx2 + ny2 * ny2 + nz2 * nz2);
  if (area2 < 1e-14) return;
  const area = 0.5 * area2;

  const cbcx = rby * rcz - rbz * rcy;
  const cbcy = rbz * rcx - rbx * rcz;
  const cbcz = rbx * rcy - rby * rcx;
  const vol = (rax * cbcx + ray * cbcy + raz * cbcz) / 6.0;

  resSubmergedVolume += vol;
  resSubmergedArea += area;
  resCobX += vol * 0.25 * (rax + rbx + rcx);
  resCobY += vol * 0.25 * (ray + rby + rcy);
  resCobZ += vol * 0.25 * (raz + rbz + rcz);

  const inv2 = 1.0 / area2;
  const unx = nx2 * inv2;
  const uny = ny2 * inv2;
  const unz = nz2 * inv2;

  const triCx = (ax + bx + cx) / 3.0;
  const triCy = (ay + by + cy) / 3.0;
  const triCz = (az + bz + cz) / 3.0;

  const rx = triCx - bodyPx;
  const ry = triCy - bodyPy;
  const rz = triCz - bodyPz;

  const vpx = bodyVx + (bodyWy * rz - bodyWz * ry) - fluidVx;
  const vpy = bodyVy + (bodyWz * rx - bodyWx * rz) - fluidVy;
  const vpz = bodyVz + (bodyWx * ry - bodyWy * rx) - fluidVz;

  const vMag = Math.sqrt(vpx * vpx + vpy * vpy + vpz * vpz);
  if (vMag < 1e-12) return;

  const vn = vpx * unx + vpy * uny + vpz * unz;
  const vtx = vpx - vn * unx;
  const vty = vpy - vn * uny;
  const vtz = vpz - vn * unz;

  const cPressure = 0.5 * FLUID_RHO * area * 1.15 * Math.abs(vn);
  const cSkin = 0.5 * FLUID_RHO * area * 0.045 * vMag + 12.0 * area;

  const fx = -cPressure * vn * unx - cSkin * vtx - 45.0 * area * vn * unx;
  const fy = -cPressure * vn * uny - cSkin * vty - 45.0 * area * vn * uny;
  const fz = -cPressure * vn * unz - cSkin * vtz - 45.0 * area * vn * unz;

  resForceX += fx;
  resForceY += fy;
  resForceZ += fz;
  resTorqueX += ry * fz - rz * fy;
  resTorqueY += rz * fx - rx * fz;
  resTorqueZ += rx * fy - ry * fx;
  resDragPower += -(fx * vpx + fy * vpy + fz * vpz);
}

export function evaluateArchimedesAndDrag(
  wx0: f64, wy0: f64, wz0: f64,
  wnx: f64, wny: f64, wnz: f64,
  fluidVx: f64, fluidVy: f64, fluidVz: f64
): void {
  transformMeshToWorld();

  resSubmergedVolume = 0.0;
  resCobX = 0.0; resCobY = 0.0; resCobZ = 0.0;
  resForceX = 0.0; resForceY = 0.0; resForceZ = 0.0;
  resTorqueX = 0.0; resTorqueY = 0.0; resTorqueZ = 0.0;
  resSubmergedArea = 0.0;
  resDragPower = 0.0;

  const tc = bodyTriCount;
  for (let t = 0; t < tc; t++) {
    const idx0 = getTriIndex(t, 0);
    const idx1 = getTriIndex(t, 1);
    const idx2 = getTriIndex(t, 2);

    const x0 = getWorldCoord(idx0, 0), y0 = getWorldCoord(idx0, 1), z0 = getWorldCoord(idx0, 2);
    const x1 = getWorldCoord(idx1, 0), y1 = getWorldCoord(idx1, 1), z1 = getWorldCoord(idx1, 2);
    const x2 = getWorldCoord(idx2, 0), y2 = getWorldCoord(idx2, 1), z2 = getWorldCoord(idx2, 2);

    const d0 = dot3(x0 - wx0, y0 - wy0, z0 - wz0, wnx, wny, wnz);
    const d1 = dot3(x1 - wx0, y1 - wy0, z1 - wz0, wnx, wny, wnz);
    const d2 = dot3(x2 - wx0, y2 - wy0, z2 - wz0, wnx, wny, wnz);

    const s0 = d0 < 0.0 ? 1 : 0;
    const s1 = d1 < 0.0 ? 1 : 0;
    const s2 = d2 < 0.0 ? 1 : 0;
    const subCount = s0 + s1 + s2;

    if (subCount == 0) continue;

    if (subCount == 3) {
      accumulateSubmergedTri(
        x0, y0, z0, x1, y1, z1, x2, y2, z2,
        wx0, wy0, wz0, fluidVx, fluidVy, fluidVz
      );
      continue;
    }

    let ax = x0, ay = y0, az = z0, da = d0;
    let bx = x1, by = y1, bz = z1, db = d1;
    let cx = x2, cy = y2, cz = z2, dc = d2;

    if (subCount == 1) {
      if (s1 == 1) {
        ax = x1; ay = y1; az = z1; da = d1;
        bx = x2; by = y2; bz = z2; db = d2;
        cx = x0; cy = y0; cz = z0; dc = d0;
      } else if (s2 == 1) {
        ax = x2; ay = y2; az = z2; da = d2;
        bx = x0; by = y0; bz = z0; db = d0;
        cx = x1; cy = y1; cz = z1; dc = d1;
      }
      const tAB = da / (da - db);
      const tAC = da / (da - dc);
      const abx = ax + tAB * (bx - ax), aby = ay + tAB * (by - ay), abz = az + tAB * (bz - az);
      const acx = ax + tAC * (cx - ax), acy = ay + tAC * (cy - ay), acz = az + tAC * (cz - az);
      accumulateSubmergedTri(
        ax, ay, az, abx, aby, abz, acx, acy, acz,
        wx0, wy0, wz0, fluidVx, fluidVy, fluidVz
      );
    } else {
      if (s1 == 0) {
        ax = x1; ay = y1; az = z1; da = d1;
        bx = x2; by = y2; bz = z2; db = d2;
        cx = x0; cy = y0; cz = z0; dc = d0;
      } else if (s2 == 0) {
        ax = x2; ay = y2; az = z2; da = d2;
        bx = x0; by = y0; bz = z0; db = d0;
        cx = x1; cy = y1; cz = z1; dc = d1;
      }
      const tAB = da / (da - db);
      const tAC = da / (da - dc);
      const abx = ax + tAB * (bx - ax), aby = ay + tAB * (by - ay), abz = az + tAB * (bz - az);
      const acx = ax + tAC * (cx - ax), acy = ay + tAC * (cy - ay), acz = az + tAC * (cz - az);
      accumulateSubmergedTri(
        bx, by, bz, cx, cy, cz, acx, acy, acz,
        wx0, wy0, wz0, fluidVx, fluidVy, fluidVz
      );
      accumulateSubmergedTri(
        bx, by, bz, acx, acy, acz, abx, aby, abz,
        wx0, wy0, wz0, fluidVx, fluidVy, fluidVz
      );
    }
  }

  const vol = resSubmergedVolume;
  if (vol > 1e-12) {
    const invV = 1.0 / vol;
    resCobX = wx0 + resCobX * invV;
    resCobY = wy0 + resCobY * invV;
    resCobZ = wz0 + resCobZ * invV;

    const fbZ = FLUID_RHO * vol * GRAVITY;
    resForceZ += fbZ;

    const rx = resCobX - bodyPx;
    const ry = resCobY - bodyPy;
    resTorqueX += ry * fbZ;
    resTorqueY += -rx * fbZ;
  } else {
    resCobX = bodyPx;
    resCobY = bodyPy;
    resCobZ = bodyPz;
  }

  resForceZ -= bodyMass * GRAVITY;
}

export function stepRigidHull(dt: f64): void {
  integrateBodyState(
    resForceX, resForceY, resForceZ,
    resTorqueX, resTorqueY, resTorqueZ,
    dt,
    rotateVecByQuatX, rotateVecByQuatY, rotateVecByQuatZ
  );
}
