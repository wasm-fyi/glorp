import { absF64, mat3FromAxisAngle } from "./math3d";
import {
  collideCylinderOBB,
  manifoldCount,
  manifoldMaxDepth,
  manifoldNormalX,
  manifoldNormalY,
  manifoldNormalZ,
  manifoldPointX,
  manifoldPointY,
  manifoldPointZ,
  manifoldPointDepth,
} from "./contact";

const BOX_ROT: usize = memory.data(72); // 9 f64s

function mix64(h: u64, x: u64): u64 {
  h ^= x;
  h *= 0x100000001b3;
  h ^= h >> 33;
  h *= 0xff51afd7ed558ccd;
  h ^= h >> 33;
  return h;
}

@inline
function qVal(v: f64): u64 {
  return <u64>(<i64>Math.round(v * 1048576.0));
}

function hashManifold(h: u64): u64 {
  const n = manifoldCount();
  h = mix64(h, <u64>n);
  if (n <= 0) return h;
  h = mix64(h, qVal(manifoldNormalX()));
  h = mix64(h, qVal(manifoldNormalY()));
  h = mix64(h, qVal(manifoldNormalZ()));
  h = mix64(h, qVal(manifoldMaxDepth()));
  for (let i: i32 = 0; i < n; i++) {
    h = mix64(h, qVal(manifoldPointX(i)));
    h = mix64(h, qVal(manifoldPointY(i)));
    h = mix64(h, qVal(manifoldPointZ(i)));
    h = mix64(h, qVal(manifoldPointDepth(i)));
  }
  return h;
}

function verifyAnalyticContacts(): bool {
  // 1. Separated case must return 0 contacts
  mat3FromAxisAngle(BOX_ROT, 0.0, 1.0, 0.0, 0.3);
  const cSep = collideCylinderOBB(
    0.0, 2.5, 0.0,
    0.0, 1.0, 0.0,
    0.5, 0.6,
    0.0, 0.0, 0.0,
    BOX_ROT,
    1.0, 0.5, 1.0
  );
  if (cSep != 0) return false;

  // 2. Upright barrel resting flat on top of box:
  //    Box top at y = 0.5, barrel bottom at y = 1.06 - 0.6 = 0.46 -> depth = 0.04
  mat3FromAxisAngle(BOX_ROT, 0.0, 1.0, 0.0, 0.4);
  const cFlat = collideCylinderOBB(
    0.15, 1.06, -0.1,
    0.0, 1.0, 0.0,
    0.45, 0.6,
    0.0, 0.0, 0.0,
    BOX_ROT,
    0.8, 0.5, 0.8
  );
  if (cFlat < 4) return false;
  if (absF64(manifoldNormalY() - 1.0) > 1e-6) return false;
  if (absF64(manifoldMaxDepth() - 0.04) > 1e-5) return false;

  // 3. Wheel rolling on inclined OBB ramp: verify ZERO polyhedral facet wobble across 64 spin angles.
  //    Ramp tilted 20 deg around Z; wheel axis aligned with Z.
  const tilt = 0.3490658503988659;
  mat3FromAxisAngle(BOX_ROT, 0.0, 0.0, 1.0, tilt);
  const nxExp = -Math.sin(tilt);
  const nyExp = Math.cos(tilt);
  // Place wheel center at distance (hy + radius - 0.025) along ramp normal
  const distN = 0.4 + 0.5 - 0.025;
  let refCount: i32 = -1;
  let refDepth: f64 = 0.0;
  let refCx: f64 = 0.0;
  let refCy: f64 = 0.0;

  for (let step: i32 = 0; step < 64; step++) {
    // Even if an external wheel mesh spins by spinAngle around Z, its analytic axis remains (0,0,1)
    const spinAngle = (<f64>step) * 0.09817477042468103;
    const axX = 0.0 * Math.cos(spinAngle);
    const axY = 0.0 * Math.sin(spinAngle);
    const cWheel = collideCylinderOBB(
      nxExp * distN, nyExp * distN, 0.1,
      axX, axY, 1.0,
      0.5, 0.2,
      0.0, 0.0, 0.0,
      BOX_ROT,
      2.0, 0.4, 1.0
    );
    if (cWheel < 2) return false;
    if (absF64(manifoldNormalX() - nxExp) > 1e-5) return false;
    if (absF64(manifoldNormalY() - nyExp) > 1e-5) return false;
    if (absF64(manifoldMaxDepth() - 0.025) > 1e-5) return false;

    let sumX: f64 = 0.0;
    let sumY: f64 = 0.0;
    for (let i: i32 = 0; i < cWheel; i++) {
      sumX += manifoldPointX(i);
      sumY += manifoldPointY(i);
    }
    const avgX = sumX / <f64>cWheel;
    const avgY = sumY / <f64>cWheel;
    if (step == 0) {
      refCount = cWheel;
      refDepth = manifoldMaxDepth();
      refCx = avgX;
      refCy = avgY;
    } else {
      if (cWheel != refCount) return false;
      if (absF64(manifoldMaxDepth() - refDepth) > 1e-9) return false;
      if (absF64(avgX - refCx) > 1e-9 || absF64(avgY - refCy) > 1e-9) return false;
    }
  }

  // 4. Cap overhanging OBB edge: circle-rect intersection must generate clipped arc + edge points
  mat3FromAxisAngle(BOX_ROT, 0.0, 1.0, 0.0, 0.0);
  const cOverhang = collideCylinderOBB(
    0.75, 0.88, 0.70,
    0.0, 1.0, 0.0,
    0.55, 0.4,
    0.0, 0.0, 0.0,
    BOX_ROT,
    0.8, 0.5, 0.8
  );
  if (cOverhang < 3) return false;
  if (absF64(manifoldMaxDepth() - 0.02) > 1e-5) return false;

  return true;
}

export function benchmark(): u64 {
  if (!verifyAnalyticContacts()) {
    return 0xDEAD000100000001;
  }

  let checksum: u64 = 0xcbf29ce484222325;
  let rng: u64 = 0x9e3779b97f4a7c15;

  // Sweep 480 diverse cylinder-vs-OBB configurations:
  // cap-face overhangs, side-barrel rollers, tilted drums, edge-on axles, and near-grazing pairs.
  for (let iter: i32 = 0; iter < 480; iter++) {
    rng ^= rng >> 12;
    rng ^= rng << 25;
    rng ^= rng >> 27;
    const u0 = (<f64>(rng & 0xFFFF)) / 65535.0;
    const u1 = (<f64>((rng >> 16) & 0xFFFF)) / 65535.0;
    const u2 = (<f64>((rng >> 32) & 0xFFFF)) / 65535.0;
    const u3 = (<f64>((rng >> 48) & 0xFFFF)) / 65535.0;

    // Oriented box rotation
    const boxAng = (u0 - 0.5) * 3.14159265;
    mat3FromAxisAngle(BOX_ROT, 0.3 + u1, 0.8 - 0.4 * u2, 0.2 + 0.5 * u3, boxAng);

    const hx = 0.6 + 0.8 * u0;
    const hy = 0.35 + 0.5 * u1;
    const hz = 0.5 + 0.7 * u2;

    const cylR = 0.25 + 0.45 * u3;
    const cylH = 0.20 + 0.55 * u1;

    const regime = iter % 4;
    let cylX: f64 = 0.0, cylY: f64 = 0.0, cylZ: f64 = 0.0;
    let axX: f64 = 0.0, axY: f64 = 1.0, axZ: f64 = 0.0;

    if (regime == 0) {
      // Cap-on-face with partial overhang
      cylX = (u0 - 0.5) * 1.4 * hx;
      cylY = hy + cylH - 0.03 * (0.2 + u2);
      cylZ = (u1 - 0.5) * 1.4 * hz;
      axX = 0.08 * (u2 - 0.5);
      axY = 1.0;
      axZ = 0.08 * (u3 - 0.5);
    } else if (regime == 1) {
      // Wheel / barrel rolling sideways across oriented box
      cylX = (u0 - 0.5) * 1.2 * hx;
      cylY = hy + cylR - 0.025 * (0.3 + u3);
      cylZ = (u1 - 0.5) * 1.2 * hz;
      axX = Math.cos(u2 * 3.14159);
      axY = 0.05 * (u3 - 0.5);
      axZ = Math.sin(u2 * 3.14159);
    } else if (regime == 2) {
      // Tilted drum hitting OBB corner/edge
      cylX = hx + 0.2 * cylR * (u0 - 0.3);
      cylY = hy + 0.2 * cylH * (u1 - 0.3);
      cylZ = (u2 - 0.5) * hz;
      axX = 0.6 * (u0 - 0.5);
      axY = 0.7;
      axZ = 0.6 * (u3 - 0.5);
    } else {
      // General 3D oriented configuration (includes some grazing / separated pairs)
      cylX = (u0 - 0.5) * 2.2 * (hx + cylR);
      cylY = (u1 - 0.5) * 2.2 * (hy + cylH);
      cylZ = (u2 - 0.5) * 2.2 * (hz + cylR);
      axX = u0 - 0.5;
      axY = u1 - 0.5 + 0.25;
      axZ = u2 - 0.5;
    }

    collideCylinderOBB(
      cylX, cylY, cylZ,
      axX, axY, axZ,
      cylR, cylH,
      0.05 * (u0 - 0.5), -0.02 * u1, 0.04 * (u2 - 0.5),
      BOX_ROT,
      hx, hy, hz
    );
    checksum = hashManifold(checksum);
  }

  return checksum;
}
