import { getVoxel, isOpaque } from "./voxel";

@inline
function occ(x: i32, y: i32, z: i32): i32 {
  return isOpaque(getVoxel(x, y, z)) ? 1 : 0;
}

@inline
function vertexAO(side1: i32, side2: i32, corner: i32): i32 {
  if (side1 != 0 && side2 != 0) return 0;
  return 3 - (side1 + side2 + corner);
}

// Compute smooth per-face ambient occlusion by evaluating the 4 corners of the
// hit voxel face and bilinearly interpolating across local face UV (u, v) in [0, 1]^2.
// Returns AO factor in [0.28, 1.0].
export function computeVoxelFaceAO(
  vx: i32,
  vy: i32,
  vz: i32,
  hitAxis: i32,
  hitSign: i32,
  u: f32,
  v: f32
): f32 {
  // Position in the air cell immediately outside the hit face
  let ax = vx;
  let ay = vy;
  let az = vz;
  if (hitAxis == 0) ax += hitSign;
  else if (hitAxis == 1) ay += hitSign;
  else az += hitSign;

  let ao00: i32 = 3;
  let ao10: i32 = 3;
  let ao01: i32 = 3;
  let ao11: i32 = 3;

  if (hitAxis == 0) {
    // Face on X plane -> local (u, v) = (y, z)
    const s0m = occ(ax, ay - 1, az);
    const s0p = occ(ax, ay + 1, az);
    const s1m = occ(ax, ay, az - 1);
    const s1p = occ(ax, ay, az + 1);
    ao00 = vertexAO(s0m, s1m, occ(ax, ay - 1, az - 1));
    ao10 = vertexAO(s0p, s1m, occ(ax, ay + 1, az - 1));
    ao01 = vertexAO(s0m, s1p, occ(ax, ay - 1, az + 1));
    ao11 = vertexAO(s0p, s1p, occ(ax, ay + 1, az + 1));
  } else if (hitAxis == 1) {
    // Face on Y plane -> local (u, v) = (x, z)
    const s0m = occ(ax - 1, ay, az);
    const s0p = occ(ax + 1, ay, az);
    const s1m = occ(ax, ay, az - 1);
    const s1p = occ(ax, ay, az + 1);
    ao00 = vertexAO(s0m, s1m, occ(ax - 1, ay, az - 1));
    ao10 = vertexAO(s0p, s1m, occ(ax + 1, ay, az - 1));
    ao01 = vertexAO(s0m, s1p, occ(ax - 1, ay, az + 1));
    ao11 = vertexAO(s0p, s1p, occ(ax + 1, ay, az + 1));
  } else {
    // Face on Z plane -> local (u, v) = (x, y)
    const s0m = occ(ax - 1, ay, az);
    const s0p = occ(ax + 1, ay, az);
    const s1m = occ(ax, ay - 1, az);
    const s1p = occ(ax, ay + 1, az);
    ao00 = vertexAO(s0m, s1m, occ(ax - 1, ay - 1, az));
    ao10 = vertexAO(s0p, s1m, occ(ax + 1, ay - 1, az));
    ao01 = vertexAO(s0m, s1p, occ(ax - 1, ay + 1, az));
    ao11 = vertexAO(s0p, s1p, occ(ax + 1, ay + 1, az));
  }

  // Bilinear interpolation of corner AO values (0..3 -> 0.28..1.0)
  const f00: f32 = <f32>(0.28 + <f32>ao00 * 0.24);
  const f10: f32 = <f32>(0.28 + <f32>ao10 * 0.24);
  const f01: f32 = <f32>(0.28 + <f32>ao01 * 0.24);
  const f11: f32 = <f32>(0.28 + <f32>ao11 * 0.24);

  const top: f32 = f00 + (f10 - f00) * u;
  const bot: f32 = f01 + (f11 - f01) * u;
  return top + (bot - top) * v;
}
