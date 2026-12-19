import { NUM_JOINTS, initStribeckTable, evalStribeckFeedforward } from "./stribeck";
import { computePotentialEnergy, computeGravityTorques } from "./gravity";
import { runControlEpisode, getLastRmsError } from "./simulator";

const TEST_Q_PTR   = memory.data(NUM_JOINTS * 8);
const TEST_TAU_PTR = memory.data(NUM_JOINTS * 8);

@inline
function fnv1a64u32(h: u64, v: u32): u64 {
  for (let s: u32 = 0; s < 32; s += 8) {
    h ^= <u64>((v >> s) & 0xff);
    h *= 1099511628211;
  }
  return h;
}

function verifyStribeckAndGravity(): bool {
  // 1. Stribeck curve odd symmetry and breakaway stiction peak
  for (let j: i32 = 0; j < NUM_JOINTS; j++) {
    const fPos: f64 = evalStribeckFeedforward(j, 0.14);
    const fNeg: f64 = evalStribeckFeedforward(j, -0.14);
    if (Math.abs(fPos + fNeg) > 1e-12) return false;

    // Peak near breakaway should exceed Stribeck valley at intermediate speed
    const fBreak: f64 = evalStribeckFeedforward(j, 0.032);
    const fMid: f64 = evalStribeckFeedforward(j, 0.25);
    if (!(fBreak > fMid)) return false;
  }

  // 2. Lagrangian gravity torque == central finite difference dU/dq across test poses
  const eps: f64 = 1e-6;
  const pose: StaticArray<f64> = [0.42, 0.35, -0.68, 0.91, -0.44, 0.77];
  for (let i: i32 = 0; i < NUM_JOINTS; i++) {
    store<f64>(TEST_Q_PTR + (<usize>i << 3), unchecked(pose[i]));
  }
  computeGravityTorques(TEST_Q_PTR, 3.25, TEST_TAU_PTR);

  for (let i: i32 = 0; i < NUM_JOINTS; i++) {
    const off: usize = <usize>i << 3;
    const orig: f64 = load<f64>(TEST_Q_PTR + off);

    store<f64>(TEST_Q_PTR + off, orig + eps);
    const uPlus: f64 = computePotentialEnergy(TEST_Q_PTR, 3.25);

    store<f64>(TEST_Q_PTR + off, orig - eps);
    const uMinus: f64 = computePotentialEnergy(TEST_Q_PTR, 3.25);

    store<f64>(TEST_Q_PTR + off, orig);

    const numGrad: f64 = (uPlus - uMinus) / (2.0 * eps);
    const anaGrad: f64 = load<f64>(TEST_TAU_PTR + off);
    if (Math.abs(numGrad - anaGrad) > 1e-5) return false;
  }

  return true;
}

export function benchmark(): u64 {
  initStribeckTable();
  if (!verifyStribeckAndGravity()) {
    return 0xDEAD0001;
  }

  let checksum: u64 = 14695981039346656037;

  // Compare PD-only vs PD + Stribeck-Coulomb + Gravity Feedforward on heavy payload hold
  checksum = runControlEpisode(1, 900, 0.001, 4.5, false, checksum);
  const rmsUncomp: f64 = getLastRmsError();

  checksum = runControlEpisode(1, 900, 0.001, 4.5, true, checksum);
  const rmsComp: f64 = getLastRmsError();

  if (!(rmsComp < rmsUncomp * 0.25)) {
    return 0xDEAD0002;
  }
  checksum = fnv1a64u32(checksum, <u32>(<i32>(rmsComp * 1048576.0)));

  // Low-velocity stick-slip reversal tracking (mode 0) across light & medium payloads
  checksum = runControlEpisode(0, 1200, 0.001, 0.5, true, checksum);
  checksum = fnv1a64u32(checksum, <u32>(<i32>(getLastRmsError() * 1048576.0)));

  checksum = runControlEpisode(0, 1200, 0.001, 3.8, true, checksum);
  checksum = fnv1a64u32(checksum, <u32>(<i32>(getLastRmsError() * 1048576.0)));

  // High-speed agile multi-joint slew (mode 2)
  checksum = runControlEpisode(2, 1200, 0.001, 2.5, true, checksum);
  checksum = fnv1a64u32(checksum, <u32>(<i32>(getLastRmsError() * 1048576.0)));

  return checksum;
}
