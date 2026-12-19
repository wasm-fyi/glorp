import {
  directorReset,
  directorUpdateStress,
  directorStepFSM,
  directorSpawnAndUpdateSquad,
  gPhase,
  gActiveCount,
  gSpawnBudget,
  gPeakCount,
  gRelaxCount,
  getUnitActive,
  getUnitRole,
  getUnitX,
  getUnitY,
  PHASE_BUILD_UP,
  PHASE_PEAK,
  PHASE_RELAX,
} from "./director";

@inline
function mix64(h: u64, x: u64): u64 {
  h ^= x;
  h *= 0x100000001b3;
  h ^= h >> 33;
  h *= 0xff51afd7ed558ccd;
  h ^= h >> 33;
  return h;
}

@inline
function qF32(x: f32): u64 {
  let c = x;
  if (c < -1000.0) c = -1000.0;
  if (c > 1000.0) c = 1000.0;
  return <u64>(<i64>(c * 1024.0));
}

function verifyFSMTransitions(): bool {
  directorReset();
  if (gPhase != PHASE_BUILD_UP) return false;

  let sawPeak = false;
  let sawRelax = false;
  for (let i: i32 = 0; i < 600; i++) {
    const s = directorUpdateStress(0.25, 0.2, 0.35, 5, 0.05);
    directorStepFSM(s, 0.05);
    if (gPhase == PHASE_PEAK) sawPeak = true;
    if (gPhase == PHASE_RELAX) {
      sawRelax = true;
      break;
    }
  }
  return sawPeak && sawRelax;
}

export function benchmark(): u64 {
  if (!verifyFSMTransitions()) return 0xDEAD0001;

  directorReset();
  let h: u64 = 0xcbf29ce484222325;

  const dt: f32 = 0.05;
  let playerX: f32 = 0.0;
  let playerY: f32 = 0.0;
  let playerYaw: f32 = 0.0;
  let playerHp: f32 = 1.0;
  let ammoRatio: f32 = 1.0;

  const totalTicks: i32 = 2400;
  for (let tick: i32 = 0; tick < totalTicks; tick++) {
    const t: f32 = <f32>tick * dt;

    playerX += Mathf.cos(t * 0.35) * 2.4 * dt;
    playerY += Mathf.sin(t * 0.25) * 2.4 * dt;
    playerYaw = Mathf.sin(t * 0.45) * 1.6;

    const nearThreats = gActiveCount;
    const dmgTaken: f32 = nearThreats > 4 ? 0.08 * <f32>(nearThreats - 3) : 0.01;
    if (gPhase == PHASE_RELAX) {
      playerHp = Mathf.min(1.0, playerHp + 0.12 * dt);
      ammoRatio = Mathf.min(1.0, ammoRatio + 0.18 * dt);
    } else {
      playerHp = Mathf.max(0.18, playerHp - dmgTaken * dt * 0.45);
      ammoRatio = Mathf.max(0.10, ammoRatio - 0.05 * dt);
      if (ammoRatio <= 0.12) ammoRatio = 0.95;
    }

    const playerDps: f32 = gPhase == PHASE_RELAX ? 25.0 : 48.0;
    const stress = directorUpdateStress(playerHp, ammoRatio, dmgTaken, nearThreats, dt);
    directorStepFSM(stress, dt);
    directorSpawnAndUpdateSquad(playerX, playerY, playerYaw, playerDps, dt);

    if ((tick & 3) == 0) {
      h = mix64(h, <u64>gPhase);
      h = mix64(h, <u64>gActiveCount);
      h = mix64(h, qF32(stress));
      h = mix64(h, qF32(gSpawnBudget));
      for (let i: i32 = 0; i < 12; i++) {
        if (getUnitActive(i) != 0) {
          h = mix64(h, <u64>getUnitRole(i));
          h = mix64(h, qF32(getUnitX(i)));
          h = mix64(h, qF32(getUnitY(i)));
        }
      }
    }
  }

  h = mix64(h, <u64>gPeakCount);
  h = mix64(h, <u64>gRelaxCount);
  return h;
}
