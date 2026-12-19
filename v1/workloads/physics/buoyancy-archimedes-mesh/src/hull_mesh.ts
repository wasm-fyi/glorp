// Procedural closed hull triangle meshes stored in static linear memory buffers (zero heap allocation)

export const MAX_VERTS: i32 = 64;
export const MAX_TRIS: i32 = 128;

export const LOCAL_VERTS_PTR: usize = memory.data(MAX_VERTS * 3 * 8);
export const WORLD_VERTS_PTR: usize = memory.data(MAX_VERTS * 3 * 8);
export const TRI_INDICES_PTR: usize = memory.data(MAX_TRIS * 3 * 4);

// Body state globals
export let bodyVertCount: i32 = 0;
export let bodyTriCount: i32 = 0;
export let bodyMass: f64 = 1000.0;
export let bodyInvIx: f64 = 1.0;
export let bodyInvIy: f64 = 1.0;
export let bodyInvIz: f64 = 1.0;

export let bodyPx: f64 = 0.0;
export let bodyPy: f64 = 0.0;
export let bodyPz: f64 = 0.0;
export let bodyVx: f64 = 0.0;
export let bodyVy: f64 = 0.0;
export let bodyVz: f64 = 0.0;
export let bodyQx: f64 = 0.0;
export let bodyQy: f64 = 0.0;
export let bodyQz: f64 = 0.0;
export let bodyQw: f64 = 1.0;
export let bodyWx: f64 = 0.0;
export let bodyWy: f64 = 0.0;
export let bodyWz: f64 = 0.0;

@inline
export function getLocalCoord(idx: i32, comp: i32): f64 {
  return load<f64>(LOCAL_VERTS_PTR + (<usize>(idx * 3 + comp) << 3));
}

@inline
export function getWorldCoord(idx: i32, comp: i32): f64 {
  return load<f64>(WORLD_VERTS_PTR + (<usize>(idx * 3 + comp) << 3));
}

@inline
export function setWorldCoord(idx: i32, comp: i32, val: f64): void {
  store<f64>(WORLD_VERTS_PTR + (<usize>(idx * 3 + comp) << 3), val);
}

@inline
export function getTriIndex(tri: i32, k: i32): i32 {
  return load<i32>(TRI_INDICES_PTR + (<usize>(tri * 3 + k) << 2));
}

function setVert(idx: i32, x: f64, y: f64, z: f64): void {
  const base = LOCAL_VERTS_PTR + (<usize>(idx * 3) << 3);
  store<f64>(base, x);
  store<f64>(base + 8, y);
  store<f64>(base + 16, z);
}

function setTri(idx: i32, a: i32, b: i32, c: i32): void {
  const base = TRI_INDICES_PTR + (<usize>(idx * 3) << 2);
  store<i32>(base, a);
  store<i32>(base + 4, b);
  store<i32>(base + 8, c);
}

export function setBodyPose(x: f64, y: f64, z: f64, vx: f64, qx: f64, qy: f64): void {
  bodyPx = x; bodyPy = y; bodyPz = z;
  bodyVx = vx; bodyVy = 0.0; bodyVz = 0.0;
  bodyWx = 0.0; bodyWy = 0.0; bodyWz = 0.0;
  const qNorm = Math.sqrt(qx * qx + qy * qy + 1.0);
  bodyQx = qx / qNorm;
  bodyQy = qy / qNorm;
  bodyQz = 0.0;
  bodyQw = 1.0 / qNorm;
}

export function integrateBodyState(
  fx: f64, fy: f64, fz: f64,
  tx: f64, ty: f64, tz: f64,
  dt: f64,
  rotX: (qx: f64, qy: f64, qz: f64, qw: f64, vx: f64, vy: f64, vz: f64) => f64,
  rotY: (qx: f64, qy: f64, qz: f64, qw: f64, vx: f64, vy: f64, vz: f64) => f64,
  rotZ: (qx: f64, qy: f64, qz: f64, qw: f64, vx: f64, vy: f64, vz: f64) => f64
): void {
  const invM = 1.0 / bodyMass;
  bodyVx += fx * invM * dt;
  bodyVy += fy * invM * dt;
  bodyVz += fz * invM * dt;

  bodyPx += bodyVx * dt;
  bodyPy += bodyVy * dt;
  bodyPz += bodyVz * dt;

  const btx = rotX(-bodyQx, -bodyQy, -bodyQz, bodyQw, tx, ty, tz);
  const bty = rotY(-bodyQx, -bodyQy, -bodyQz, bodyQw, tx, ty, tz);
  const btz = rotZ(-bodyQx, -bodyQy, -bodyQz, bodyQw, tx, ty, tz);

  const dwx = btx * bodyInvIx * dt;
  const dwy = bty * bodyInvIy * dt;
  const dwz = btz * bodyInvIz * dt;

  bodyWx += rotX(bodyQx, bodyQy, bodyQz, bodyQw, dwx, dwy, dwz);
  bodyWy += rotY(bodyQx, bodyQy, bodyQz, bodyQw, dwx, dwy, dwz);
  bodyWz += rotZ(bodyQx, bodyQy, bodyQz, bodyQw, dwx, dwy, dwz);

  const hdt = 0.5 * dt;
  const qx = bodyQx, qy = bodyQy, qz = bodyQz, qw = bodyQw;
  const wx = bodyWx, wy = bodyWy, wz = bodyWz;

  const nqx = qx + hdt * (wx * qw + wy * qz - wz * qy);
  const nqy = qy + hdt * (wy * qw + wz * qx - wx * qz);
  const nqz = qz + hdt * (wz * qw + wx * qy - wy * qx);
  const nqw = qw + hdt * (-wx * qx - wy * qy - wz * qz);

  const invQ = 1.0 / Math.sqrt(nqx * nqx + nqy * nqy + nqz * nqz + nqw * nqw);
  bodyQx = nqx * invQ;
  bodyQy = nqy * invQ;
  bodyQz = nqz * invQ;
  bodyQw = nqw * invQ;
}

export function buildBoxBarge(lx: f64, ly: f64, lz: f64, mass: f64): void {
  const hx = 0.5 * lx;
  const hy = 0.5 * ly;
  const hz = 0.5 * lz;

  setVert(0, -hx, -hy, -hz);
  setVert(1,  hx, -hy, -hz);
  setVert(2,  hx,  hy, -hz);
  setVert(3, -hx,  hy, -hz);
  setVert(4, -hx, -hy,  hz);
  setVert(5,  hx, -hy,  hz);
  setVert(6,  hx,  hy,  hz);
  setVert(7, -hx,  hy,  hz);

  setTri(0, 0, 2, 1); setTri(1, 0, 3, 2);
  setTri(2, 4, 5, 6); setTri(3, 4, 6, 7);
  setTri(4, 1, 2, 6); setTri(5, 1, 6, 5);
  setTri(6, 0, 4, 7); setTri(7, 0, 7, 3);
  setTri(8, 3, 7, 6); setTri(9, 3, 6, 2);
  setTri(10, 0, 1, 5); setTri(11, 0, 5, 4);

  bodyVertCount = 8;
  bodyTriCount = 12;
  bodyMass = mass;
  bodyInvIx = 12.0 / (mass * (ly * ly + lz * lz));
  bodyInvIy = 12.0 / (mass * (lx * lx + lz * lz));
  bodyInvIz = 12.0 / (mass * (lx * lx + ly * ly));
  setBodyPose(0.0, 0.0, 0.0, 0.0, 0.0, 0.0);
}

export function buildVHullVessel(length: f64, beam: f64, depth: f64, mass: f64): void {
  const numStations: i32 = 6;
  let vIdx: i32 = 0;
  for (let s = 0; s < numStations; s++) {
    const u = f64(s) / f64(numStations - 1);
    const x = -0.5 * length + u * 0.90 * length;
    const taper = 1.0 - 0.82 * u * u;
    const hw = 0.5 * beam * taper;
    const keelZ = -0.5 * depth * (1.0 - 0.35 * u * u);
    const chineZ = -0.16 * depth * (1.0 - 0.20 * u);
    const deckZ = 0.5 * depth * (1.0 + 0.15 * u);

    setVert(vIdx++, x, 0.0, keelZ);
    setVert(vIdx++, x, hw, chineZ);
    setVert(vIdx++, x, hw * 1.12, deckZ);
    setVert(vIdx++, x, -hw * 1.12, deckZ);
    setVert(vIdx++, x, -hw, chineZ);
  }
  const sternCenter = vIdx++;
  setVert(sternCenter, -0.5 * length, 0.0, 0.05 * depth);
  const bowTip = vIdx++;
  setVert(bowTip, 0.5 * length, 0.0, 0.48 * depth);

  let tIdx: i32 = 0;
  for (let s = 0; s < numStations - 1; s++) {
    const b0 = s * 5;
    const b1 = (s + 1) * 5;
    for (let k = 0; k < 5; k++) {
      const kn = (k + 1) % 5;
      const p00 = b0 + k;
      const p01 = b0 + kn;
      const p10 = b1 + k;
      const p11 = b1 + kn;
      setTri(tIdx++, p00, p10, p11);
      setTri(tIdx++, p00, p11, p01);
    }
  }
  for (let k = 0; k < 5; k++) {
    const kn = (k + 1) % 5;
    setTri(tIdx++, sternCenter, kn, k);
  }
  const bowBase = (numStations - 1) * 5;
  for (let k = 0; k < 5; k++) {
    const kn = (k + 1) % 5;
    setTri(tIdx++, bowTip, bowBase + k, bowBase + kn);
  }

  bodyVertCount = vIdx;
  bodyTriCount = tIdx;
  bodyMass = mass;
  bodyInvIx = 12.0 / (mass * (beam * beam + depth * depth));
  bodyInvIy = 12.0 / (mass * (length * length + depth * depth));
  bodyInvIz = 12.0 / (mass * (length * length + beam * beam));
  setBodyPose(0.0, 0.0, 0.0, 0.0, 0.0, 0.0);
}
