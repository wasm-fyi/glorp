import "./abort";
import { HASH_SCRATCH_PTR, Y_PTR, integrateRk87 } from "./verner";
import {
  arenstorfJacobi,
  initSolarSystem,
  keplerEnergy,
  rhsArenstorf,
  rhsKepler,
  rhsSolarSystem,
  solarSystemEnergy,
} from "./orbits";

function mix64(h: u64, x: u64): u64 {
  let z = h ^ x;
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
  return z ^ (z >> 31);
}

function quantizeF64(v: f64, scale: f64): u64 {
  let s = v * scale;
  if (s > 4e15) s = 4e15;
  if (s < -4e15) s = -4e15;
  return <u64><i64>s;
}

function relaxedSimdDigest(q0: u64, q1: u64, q2: u64, q3: u64): u64 {
  store<u64>(HASH_SCRATCH_PTR, q0);
  store<u64>(HASH_SCRATCH_PTR + 8, q1);
  store<u64>(HASH_SCRATCH_PTR + 16, q2);
  store<u64>(HASH_SCRATCH_PTR + 24, q3);

  const v0 = v128.load(HASH_SCRATCH_PTR);
  const v1 = v128.load(HASH_SCRATCH_PTR + 16);
  const perm = i8x16(5, 14, 2, 11, 8, 1, 15, 4, 12, 7, 0, 9, 3, 13, 6, 10);
  const wt = i8x16(13, 29, 43, 67, 17, 37, 59, 89, 19, 41, 71, 103, 23, 53, 83, 113);
  const seed = i32x4(0x9e3779b9, 0x85ebca77, 0xc2b2ae3d, 0x27d4eb2f);

  const sw0 = i8x16.relaxed_swizzle(v0, perm);
  const sw1 = i8x16.relaxed_swizzle(v1, perm);
  const d0 = i32x4.relaxed_dot_i8x16_i7x16_add_s(sw0, wt, seed);
  const d1 = i32x4.relaxed_dot_i8x16_i7x16_add_s(sw1, wt, d0);

  const lo = (<u64><u32>i32x4.extract_lane(d1, 0)) | ((<u64><u32>i32x4.extract_lane(d1, 1)) << 32);
  const hi = (<u64><u32>i32x4.extract_lane(d1, 2)) | ((<u64><u32>i32x4.extract_lane(d1, 3)) << 32);
  return mix64(lo, hi);
}

export function benchmark(): u64 {
  let h: u64 = 0xcbf29ce484222325;

  // 1. Eccentric Kepler 2-body orbit (e = 0.75, 4 full periods)
  const ecc: f64 = 0.75;
  store<f64>(Y_PTR, 1.0 - ecc);
  store<f64>(Y_PTR + 8, 0.0);
  store<f64>(Y_PTR + 16, 0.0);
  store<f64>(Y_PTR + 24, Math.sqrt((1.0 + ecc) / (1.0 - ecc)));
  const e0Kep = keplerEnergy(Y_PTR);
  const stKep = integrateRk87(4, rhsKepler, 0.0, 8.0 * Math.PI, 0.02, 1e-13, 1e-14, 5000);
  const dEKep = Math.abs(keplerEnergy(Y_PTR) - e0Kep);

  h = mix64(h, <u64>stKep.accepted);
  h = mix64(h, dEKep < 1e-12 ? 1 : 0);
  h = mix64(h, relaxedSimdDigest(
    quantizeF64(load<f64>(Y_PTR), 1e11),
    quantizeF64(load<f64>(Y_PTR + 8), 1e11),
    quantizeF64(load<f64>(Y_PTR + 16), 1e11),
    quantizeF64(load<f64>(Y_PTR + 24), 1e11)
  ));

  // 2. Arenstorf restricted 3-body periodic orbit (full period T = 17.0652165601579626)
  const tAren: f64 = 17.0652165601579626;
  store<f64>(Y_PTR, 0.994);
  store<f64>(Y_PTR + 8, 0.0);
  store<f64>(Y_PTR + 16, 0.0);
  store<f64>(Y_PTR + 24, -2.0015851063790825);
  const j0 = arenstorfJacobi(Y_PTR);
  const stAren = integrateRk87(4, rhsArenstorf, 0.0, tAren, 0.005, 1e-13, 1e-14, 6000);
  const dJ = Math.abs(arenstorfJacobi(Y_PTR) - j0);

  h = mix64(h, <u64>stAren.accepted);
  h = mix64(h, dJ < 1e-10 ? 1 : 0);
  h = mix64(h, relaxedSimdDigest(
    quantizeF64(load<f64>(Y_PTR), 1e10),
    quantizeF64(load<f64>(Y_PTR + 8), 1e10),
    quantizeF64(load<f64>(Y_PTR + 16), 1e10),
    quantizeF64(load<f64>(Y_PTR + 24), 1e10)
  ));

  // 3. 5-Body Outer Solar System (2,000 days)
  initSolarSystem();
  const e0Sol = solarSystemEnergy(Y_PTR);
  const stSol = integrateRk87(30, rhsSolarSystem, 0.0, 2000.0, 10.0, 1e-13, 1e-15, 2000);
  const dESol = Math.abs(solarSystemEnergy(Y_PTR) - e0Sol);

  h = mix64(h, <u64>stSol.accepted);
  h = mix64(h, dESol < 1e-14 ? 1 : 0);
  for (let b: i32 = 0; b < 5; b++) {
    const off = <usize>(b * 48);
    h = mix64(h, relaxedSimdDigest(
      quantizeF64(load<f64>(Y_PTR + off), 1e9),
      quantizeF64(load<f64>(Y_PTR + off + 8), 1e9),
      quantizeF64(load<f64>(Y_PTR + off + 16), 1e9),
      quantizeF64(load<f64>(Y_PTR + off + 24), 1e11)
    ));
  }

  return h;
}
