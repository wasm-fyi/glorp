import { Y_PTR } from "./verner";

// 1. Kepler 2-body problem: y = [x, y, vx, vy]
export function rhsKepler(_t: f64, yPtr: usize, kPtr: usize): void {
  const x = load<f64>(yPtr);
  const y = load<f64>(yPtr + 8);
  const vx = load<f64>(yPtr + 16);
  const vy = load<f64>(yPtr + 24);
  const r2 = x * x + y * y;
  const r3 = r2 * Math.sqrt(r2);
  const invR3 = -1.0 / r3;
  store<f64>(kPtr, vx);
  store<f64>(kPtr + 8, vy);
  store<f64>(kPtr + 16, x * invR3);
  store<f64>(kPtr + 24, y * invR3);
}

export function keplerEnergy(yPtr: usize): f64 {
  const x = load<f64>(yPtr);
  const y = load<f64>(yPtr + 8);
  const vx = load<f64>(yPtr + 16);
  const vy = load<f64>(yPtr + 24);
  return 0.5 * (vx * vx + vy * vy) - 1.0 / Math.sqrt(x * x + y * y);
}

// 2. Arenstorf restricted 3-body periodic orbit: y = [x, y, vx, vy]
const AREN_MU: f64 = 0.012277471;
const AREN_MU1: f64 = 1.0 - AREN_MU;

export function rhsArenstorf(_t: f64, yPtr: usize, kPtr: usize): void {
  const x = load<f64>(yPtr);
  const y = load<f64>(yPtr + 8);
  const vx = load<f64>(yPtr + 16);
  const vy = load<f64>(yPtr + 24);

  const xm = x + AREN_MU;
  const x1 = x - AREN_MU1;
  const yy = y * y;
  const r1sq = xm * xm + yy;
  const r2sq = x1 * x1 + yy;
  const d1 = r1sq * Math.sqrt(r1sq);
  const d2 = r2sq * Math.sqrt(r2sq);

  const ax = x + 2.0 * vy - AREN_MU1 * (xm / d1) - AREN_MU * (x1 / d2);
  const ay = y - 2.0 * vx - AREN_MU1 * (y / d1) - AREN_MU * (y / d2);

  store<f64>(kPtr, vx);
  store<f64>(kPtr + 8, vy);
  store<f64>(kPtr + 16, ax);
  store<f64>(kPtr + 24, ay);
}

export function arenstorfJacobi(yPtr: usize): f64 {
  const x = load<f64>(yPtr);
  const y = load<f64>(yPtr + 8);
  const vx = load<f64>(yPtr + 16);
  const vy = load<f64>(yPtr + 24);
  const r1 = Math.sqrt((x + AREN_MU) * (x + AREN_MU) + y * y);
  const r2 = Math.sqrt((x - AREN_MU1) * (x - AREN_MU1) + y * y);
  return x * x + y * y + 2.0 * (AREN_MU1 / r1 + AREN_MU / r2) - (vx * vx + vy * vy);
}

// 3. 5-body Outer Solar System (Sun + Jupiter + Saturn + Uranus + Neptune), 30 state vars
const MASSES: StaticArray<f64> = [
  1.00000597682,
  0.000954786104043,
  0.000285583733151,
  0.0000437273164546,
  0.0000517759138449,
];
const G_SOLAR: f64 = 2.95912208286e-4; // AU^3 / (Msun * day^2)

export function initSolarSystem(): void {
  // Position (AU) and velocity (AU/day) for Sun + 4 gas giants
  const initState: StaticArray<f64> = [
    // Sun
    0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
    // Jupiter
    -3.5023653, -3.8169847, -1.5507963, 0.00565429, -0.00412490, -0.00190589,
    // Saturn
    9.0755314, -3.0458353, -1.6483708, 0.00168318, 0.00483525, 0.00192462,
    // Uranus
    8.3101420, -16.2901086, -7.2521278, 0.00354178, 0.00137102, 0.00055029,
    // Neptune
    11.4707666, -25.7294829, -10.8169456, 0.00288930, 0.00114527, 0.00039677,
  ];
  for (let i: i32 = 0; i < 30; i++) {
    store<f64>(Y_PTR + <usize>(i << 3), unchecked(initState[i]));
  }
}

export function rhsSolarSystem(_t: f64, yPtr: usize, kPtr: usize): void {
  for (let b: i32 = 0; b < 5; b++) {
    const off = <usize>(b * 48);
    store<f64>(kPtr + off, load<f64>(yPtr + off + 24));
    store<f64>(kPtr + off + 8, load<f64>(yPtr + off + 32));
    store<f64>(kPtr + off + 16, load<f64>(yPtr + off + 40));
    store<f64>(kPtr + off + 24, 0.0);
    store<f64>(kPtr + off + 32, 0.0);
    store<f64>(kPtr + off + 40, 0.0);
  }

  for (let i: i32 = 0; i < 5; i++) {
    const ioff = <usize>(i * 48);
    const xi = load<f64>(yPtr + ioff);
    const yi = load<f64>(yPtr + ioff + 8);
    const zi = load<f64>(yPtr + ioff + 16);
    const mi = unchecked(MASSES[i]);

    for (let j: i32 = i + 1; j < 5; j++) {
      const joff = <usize>(j * 48);
      const dx = load<f64>(yPtr + joff) - xi;
      const dy = load<f64>(yPtr + joff + 8) - yi;
      const dz = load<f64>(yPtr + joff + 16) - zi;
      const r2 = dx * dx + dy * dy + dz * dz;
      const invR3 = G_SOLAR / (r2 * Math.sqrt(r2));

      const mj = unchecked(MASSES[j]);
      const si = mj * invR3;
      const sj = mi * invR3;

      store<f64>(kPtr + ioff + 24, load<f64>(kPtr + ioff + 24) + dx * si);
      store<f64>(kPtr + ioff + 32, load<f64>(kPtr + ioff + 32) + dy * si);
      store<f64>(kPtr + ioff + 40, load<f64>(kPtr + ioff + 40) + dz * si);

      store<f64>(kPtr + joff + 24, load<f64>(kPtr + joff + 24) - dx * sj);
      store<f64>(kPtr + joff + 32, load<f64>(kPtr + joff + 32) - dy * sj);
      store<f64>(kPtr + joff + 40, load<f64>(kPtr + joff + 40) - dz * sj);
    }
  }
}

export function solarSystemEnergy(yPtr: usize): f64 {
  let e: f64 = 0.0;
  for (let i: i32 = 0; i < 5; i++) {
    const ioff = <usize>(i * 48);
    const vx = load<f64>(yPtr + ioff + 24);
    const vy = load<f64>(yPtr + ioff + 32);
    const vz = load<f64>(yPtr + ioff + 40);
    const mi = unchecked(MASSES[i]);
    e += 0.5 * mi * (vx * vx + vy * vy + vz * vz);
    const xi = load<f64>(yPtr + ioff);
    const yi = load<f64>(yPtr + ioff + 8);
    const zi = load<f64>(yPtr + ioff + 16);
    for (let j: i32 = i + 1; j < 5; j++) {
      const joff = <usize>(j * 48);
      const dx = load<f64>(yPtr + joff) - xi;
      const dy = load<f64>(yPtr + joff + 8) - yi;
      const dz = load<f64>(yPtr + joff + 16) - zi;
      const r = Math.sqrt(dx * dx + dy * dy + dz * dz);
      e -= G_SOLAR * mi * unchecked(MASSES[j]) / r;
    }
  }
  return e;
}
