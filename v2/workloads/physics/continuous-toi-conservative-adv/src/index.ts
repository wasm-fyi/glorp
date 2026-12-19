import "./abort";
import { storeVec3, sinPoly, cosPoly, quatNormalize } from "./math3d";
import { HULL_HEADER_BYTES, HULL_STRIDE } from "./gjk";
import { MOTION_STRIDE, conservativeAdvancementTOI, TOI_RESULT } from "./ca_toi";

// 8 distinct convex hull archetypes + 48 dynamic body pairs
const NUM_ARCHETYPES: i32 = 8;
const NUM_PAIRS: i32 = 48;

const HULL_BANK: usize = memory.data(NUM_ARCHETYPES * HULL_STRIDE);
const MOTIONS_A: usize = memory.data(NUM_PAIRS * MOTION_STRIDE);
const MOTIONS_B: usize = memory.data(NUM_PAIRS * MOTION_STRIDE);
const MOTIONS_A_BACKUP: usize = memory.data(NUM_PAIRS * MOTION_STRIDE);
const PAIR_HULL_A: usize = memory.data(NUM_PAIRS * 4);
const PAIR_HULL_B: usize = memory.data(NUM_PAIRS * 4);
const QUANT_RESULTS: usize = memory.data(NUM_PAIRS * 16);

function finalizeHullBounds(hullIdx: i32, numVerts: i32): void {
  const hp = HULL_BANK + <usize>(hullIdx * HULL_STRIDE);
  store<i32>(hp, numVerts);
  const vb = hp + HULL_HEADER_BYTES;
  let rMaxSq: f32 = 0.0;
  for (let i: i32 = 0; i < numVerts; i++) {
    const vp = vb + (<usize>i << 4);
    const x = load<f32>(vp);
    const y = load<f32>(vp + 4);
    const z = load<f32>(vp + 8);
    const dSq = x * x + y * y + z * z;
    if (dSq > rMaxSq) rMaxSq = dSq;
  }
  store<f32>(hp + 4, Mathf.sqrt(rMaxSq));
  store<f32>(hp + 8, 0.001);
  store<f32>(hp + 12, 0.0);
}

function buildBoxHull(hullIdx: i32, hx: f32, hy: f32, hz: f32): void {
  const vb = HULL_BANK + <usize>(hullIdx * HULL_STRIDE) + HULL_HEADER_BYTES;
  let k: i32 = 0;
  for (let sx: i32 = -1; sx <= 1; sx += 2) {
    for (let sy: i32 = -1; sy <= 1; sy += 2) {
      for (let sz: i32 = -1; sz <= 1; sz += 2) {
        storeVec3(vb + (<usize>k << 4), <f32>sx * hx, <f32>sy * hy, <f32>sz * hz);
        k++;
      }
    }
  }
  finalizeHullBounds(hullIdx, 8);
}

function buildBulletHull(hullIdx: i32, radius: f32, halfLen: f32): void {
  const vb = HULL_BANK + <usize>(hullIdx * HULL_STRIDE) + HULL_HEADER_BYTES;
  // 6-gon base + tapered nose tip + flat tail (14 verts)
  for (let i: i32 = 0; i < 6; i++) {
    const a: f32 = (<f32>i / 6.0) * 6.2831853;
    const ca = cosPoly(a);
    const sa = sinPoly(a);
    storeVec3(vb + (<usize>i << 4), -halfLen * 0.6, ca * radius, sa * radius);
    storeVec3(vb + (<usize>(i + 6) << 4), halfLen * 0.45, ca * radius * 0.55, sa * radius * 0.55);
  }
  storeVec3(vb + (<usize>12 << 4), halfLen * 1.35, 0.0, 0.0);
  storeVec3(vb + (<usize>13 << 4), -halfLen, 0.0, 0.0);
  finalizeHullBounds(hullIdx, 14);
}

function buildPrismWedgeHull(hullIdx: i32, sx: f32, sy: f32, sz: f32): void {
  const vb = HULL_BANK + <usize>(hullIdx * HULL_STRIDE) + HULL_HEADER_BYTES;
  storeVec3(vb + 0,  -sx, -sy, -sz);
  storeVec3(vb + 16,  sx, -sy, -sz);
  storeVec3(vb + 32,  sx, -sy,  sz);
  storeVec3(vb + 48, -sx, -sy,  sz);
  storeVec3(vb + 64, -sx * 0.4, sy, -sz * 0.35);
  storeVec3(vb + 80,  sx * 0.4, sy,  sz * 0.35);
  finalizeHullBounds(hullIdx, 6);
}

function initHullBank(): void {
  memory.fill(HULL_BANK, 0, NUM_ARCHETYPES * HULL_STRIDE);
  buildBulletHull(0, 0.045, 0.16);       // 0: high-speed spinning bullet
  buildBoxHull(1, 0.012, 1.4, 1.4);      // 1: ultra-thin plank/wall (2.4cm thick!)
  buildBoxHull(2, 0.06, 0.06, 1.25);     // 2: long spinning rod/blade
  buildPrismWedgeHull(3, 0.45, 0.32, 0.55); // 3: bevelled wedge
  buildBoxHull(4, 0.35, 0.35, 0.35);     // 4: cube
  buildBulletHull(5, 0.09, 0.38);        // 5: artillery shell
  buildBoxHull(6, 1.8, 0.018, 0.8);      // 6: thin horizontal shelf
  buildPrismWedgeHull(7, 0.18, 0.65, 0.18); // 7: spinning fin
}

function setMotion(
  base: usize, idx: i32,
  px: f32, py: f32, pz: f32,
  qx: f32, qy: f32, qz: f32, qw: f32,
  vx: f32, vy: f32, vz: f32,
  wx: f32, wy: f32, wz: f32
): void {
  const m = base + <usize>(idx * MOTION_STRIDE);
  storeVec3(m, px, py, pz);
  store<f32>(m + 16, qx); store<f32>(m + 20, qy); store<f32>(m + 24, qz); store<f32>(m + 28, qw);
  quatNormalize(m + 16);
  storeVec3(m + 32, vx, vy, vz);
  storeVec3(m + 48, wx, wy, wz);
}

// Deterministic LCG PRNG for varied swept collision configurations
let gSeed: u32 = 0x13579BDF;
function nextRandF32(): f32 {
  gSeed = gSeed * 1664525 + 1013904223;
  return <f32>(gSeed >>> 8) / 16777216.0;
}

function initSweepPairs(): void {
  gSeed = 0x13579BDF;
  for (let i: i32 = 0; i < NUM_PAIRS; i++) {
    let hA: i32 = i % NUM_ARCHETYPES;
    let hB: i32 = (i * 3 + 1) % NUM_ARCHETYPES;

    if (i == 0) {
      // Canonical anti-tunneling test: fast spinning bullet fired at ultra-thin plank
      hA = 0; hB = 1;
      setMotion(MOTIONS_A, i, -1.6, 0.1, 0.05,  0.0, 0.1, 0.0, 1.0,  210.0, -2.0, 1.5,   95.0, 18.0, -12.0);
      setMotion(MOTIONS_B, i,  0.8, 0.0, 0.0,   0.0, 0.0, 0.05, 1.0,  0.0, 0.0, 0.0,      0.0, 0.0, 0.0);
    } else if (i == 1) {
      // Spinning blade sweeping across a thin horizontal shelf (guaranteed miss parallel offset)
      hA = 2; hB = 6;
      setMotion(MOTIONS_A, i, -1.2, 0.65, 0.0,  0.2, 0.0, 0.0, 1.0,   80.0, 0.0, 0.0,     0.0, 42.0, 0.0);
      setMotion(MOTIONS_B, i,  0.0, -1.2, 0.0,  0.0, 0.0, 0.0, 1.0,   0.0, 0.0, 0.0,     0.0, 0.0, 0.0);
    } else {
      const dist: f32 = 1.4 + nextRandF32() * 2.2;
      const aimMiss: f32 = (i % 4 == 3) ? (2.8 + nextRandF32() * 1.5) : ((nextRandF32() - 0.5) * 0.65);
      const speed: f32 = 60.0 + nextRandF32() * 140.0;
      const spin: f32 = (nextRandF32() - 0.5) * 90.0;
      const q1 = nextRandF32() - 0.5;
      const q2 = nextRandF32() - 0.5;
      const q3 = nextRandF32() - 0.5;

      setMotion(
        MOTIONS_A, i,
        -dist, aimMiss, (nextRandF32() - 0.5) * 0.5,
        q1, q2, q3, 1.0,
        speed, (nextRandF32() - 0.5) * 8.0, (nextRandF32() - 0.5) * 8.0,
        spin, (nextRandF32() - 0.5) * 55.0, (nextRandF32() - 0.5) * 55.0
      );
      setMotion(
        MOTIONS_B, i,
        0.7 + nextRandF32() * 0.6, (nextRandF32() - 0.5) * 0.3, (nextRandF32() - 0.5) * 0.3,
        q2, -q1, q3, 1.0,
        -12.0 * nextRandF32(), (nextRandF32() - 0.5) * 4.0, (nextRandF32() - 0.5) * 4.0,
        (nextRandF32() - 0.5) * 30.0, (nextRandF32() - 0.5) * 30.0, (nextRandF32() - 0.5) * 30.0
      );
    }

    store<i32>(PAIR_HULL_A + (<usize>i << 2), hA);
    store<i32>(PAIR_HULL_B + (<usize>i << 2), hB);
  }
  // Bulk-memory copy backup of initial motions
  memory.copy(MOTIONS_A_BACKUP, MOTIONS_A, <usize>(NUM_PAIRS * MOTION_STRIDE));
}

// Multi-value helper returning packed pair (hits << 32) | iters via two-step or struct;
// AssemblyScript also emits multi-value when returning tuples or small values inlined.
export function benchmark(): u64 {
  initHullBank();
  initSweepPairs();

  const dt: f32 = 1.0 / 60.0;

  // Self-check 1: Bullet at x=-1.6 moving +210 m/s over dt=1/60 (travels 3.5m) MUST hit thin plank at x=0.8
  // Analytical linear TOI ~ (2.4 - 0.216) / 3.5 ~ 0.62
  const hit0 = conservativeAdvancementTOI(
    HULL_BANK + <usize>(load<i32>(PAIR_HULL_A) * HULL_STRIDE),
    MOTIONS_A,
    HULL_BANK + <usize>(load<i32>(PAIR_HULL_B) * HULL_STRIDE),
    MOTIONS_B,
    dt,
    1.0
  );
  const toi0 = load<f32>(TOI_RESULT);
  if (hit0 != 1 || toi0 <= 0.1 || toi0 >= 0.9) {
    return 0xDEAD0001;
  }

  // Self-check 2: Parallel separated pair (i=1) MUST report miss (hit == 0, toi == 1.0)
  const hit1 = conservativeAdvancementTOI(
    HULL_BANK + <usize>(load<i32>(PAIR_HULL_A + 4) * HULL_STRIDE),
    MOTIONS_A + <usize>MOTION_STRIDE,
    HULL_BANK + <usize>(load<i32>(PAIR_HULL_B + 4) * HULL_STRIDE),
    MOTIONS_B + <usize>MOTION_STRIDE,
    dt,
    1.0
  );
  if (hit1 != 0) {
    return 0xDEAD0002;
  }

  // Run 3 progressive sweeps (substepped motion perturbation between passes)
  let totalHits: i32 = 0;
  let totalCaIters: i32 = 0;
  let totalGjkCalls: i32 = 0;

  for (let pass: i32 = 0; pass < 3; pass++) {
    // Restore clean initial motions on pass 0 using bulk-memory copy
    if (pass == 0) {
      memory.copy(MOTIONS_A, MOTIONS_A_BACKUP, <usize>(NUM_PAIRS * MOTION_STRIDE));
    }

    for (let i: i32 = 0; i < NUM_PAIRS; i++) {
      const hA = HULL_BANK + <usize>(load<i32>(PAIR_HULL_A + (<usize>i << 2)) * HULL_STRIDE);
      const hB = HULL_BANK + <usize>(load<i32>(PAIR_HULL_B + (<usize>i << 2)) * HULL_STRIDE);
      const mA = MOTIONS_A + <usize>(i * MOTION_STRIDE);
      const mB = MOTIONS_B + <usize>(i * MOTION_STRIDE);

      const hit = conservativeAdvancementTOI(hA, mA, hB, mB, dt, 1.0);
      totalHits += hit;
      totalCaIters += load<i32>(TOI_RESULT + 8);
      totalGjkCalls += load<i32>(TOI_RESULT + 12);

      // Pack [toi, nx, ny, nz] into QUANT_RESULTS via SIMD128 trunc_sat
      const toiVal = load<f32>(TOI_RESULT);
      const nVec = v128.load(TOI_RESULT + 16);
      const pack = f32x4.replace_lane(nVec, 3, toiVal);
      const scaled = f32x4.mul(pack, f32x4.splat(10000.0));
      v128.store(QUANT_RESULTS + (<usize>i << 4), i32x4.trunc_sat_f32x4_s(scaled));

      // Apply conservative bounce response on A's velocity if hit, for next pass
      if (hit == 1) {
        const vx = load<f32>(mA + 32);
        const vy = load<f32>(mA + 36);
        const vz = load<f32>(mA + 40);
        const nx = load<f32>(TOI_RESULT + 16);
        const ny = load<f32>(TOI_RESULT + 20);
        const nz = load<f32>(TOI_RESULT + 24);
        const vn = vx * nx + vy * ny + vz * nz;
        store<f32>(mA + 32, vx - 1.5 * vn * nx);
        store<f32>(mA + 36, vy - 1.5 * vn * ny);
        store<f32>(mA + 40, vz - 1.5 * vn * nz);
      } else {
        // Advance slightly closer for next pass
        store<f32>(mA, load<f32>(mA) + 0.35);
      }
    }
  }

  let hash: u64 = 14695981039346656037;
  hash ^= <u64>totalHits; hash *= 1099511628211;
  hash ^= <u64>totalCaIters; hash *= 1099511628211;
  hash ^= <u64>totalGjkCalls; hash *= 1099511628211;
  for (let i: i32 = 0; i < NUM_PAIRS * 4; i++) {
    const q = load<u32>(QUANT_RESULTS + (<usize>i << 2));
    hash ^= <u64>q;
    hash *= 1099511628211;
  }
  return hash;
}
