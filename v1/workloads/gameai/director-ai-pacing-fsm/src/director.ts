export const PHASE_BUILD_UP: i32 = 0;
export const PHASE_PEAK: i32 = 1;
export const PHASE_SUSTAIN_PEAK: i32 = 2;
export const PHASE_RELAX: i32 = 3;

export const ROLE_SUPPRESS: i32 = 0;
export const ROLE_FLANK_LEFT: i32 = 1;
export const ROLE_FLANK_RIGHT: i32 = 2;
export const ROLE_RUSH: i32 = 3;
export const ROLE_OVERWATCH: i32 = 4;

const STRESS_WIN: i32 = 16;
const MAX_SQUAD: i32 = 12;

const STRESS_BUF_PTR = memory.data(STRESS_WIN * 4);
const UNIT_X_PTR = memory.data(MAX_SQUAD * 4);
const UNIT_Y_PTR = memory.data(MAX_SQUAD * 4);
const UNIT_HP_PTR = memory.data(MAX_SQUAD * 4);
const UNIT_ROLE_PTR = memory.data(MAX_SQUAD * 4);
const UNIT_ACTIVE_PTR = memory.data(MAX_SQUAD * 4);
const UNIT_TYPE_PTR = memory.data(MAX_SQUAD * 4);

export let gPhase: i32 = PHASE_BUILD_UP;
export let gPhaseTimer: f32 = 0.0;
export let gStressFast: f32 = 0.15;
export let gStressSlow: f32 = 0.15;
export let gStressWinSum: f32 = 0.0;
export let gStressWinIdx: i32 = 0;
export let gSpawnBudget: f32 = 12.0;
export let gActiveCount: i32 = 0;
export let gPeakCount: i32 = 0;
export let gRelaxCount: i32 = 0;
let gRngState: u32 = 0x9e3779b9;

@inline
function clampF32(v: f32, lo: f32, hi: f32): f32 {
  if (v < lo) return lo;
  if (v > hi) return hi;
  return v;
}

@inline
function nextRand(): u32 {
  let x = gRngState;
  x ^= x << 13;
  x ^= x >> 17;
  x ^= x << 5;
  gRngState = x;
  return x;
}

@inline
function randF32(): f32 {
  return <f32>(nextRand() & 0xffff) / 65535.0;
}

export function directorReset(): void {
  gPhase = PHASE_BUILD_UP;
  gPhaseTimer = 0.0;
  gStressFast = 0.15;
  gStressSlow = 0.15;
  gStressWinSum = 0.15 * <f32>STRESS_WIN;
  gStressWinIdx = 0;
  gSpawnBudget = 12.0;
  gActiveCount = 0;
  gPeakCount = 0;
  gRelaxCount = 0;
  gRngState = 0x9e3779b9;

  for (let i: i32 = 0; i < STRESS_WIN; i++) {
    store<f32>(STRESS_BUF_PTR + (<usize>i << 2), 0.15);
  }
  for (let i: i32 = 0; i < MAX_SQUAD; i++) {
    store<f32>(UNIT_X_PTR + (<usize>i << 2), 0.0);
    store<f32>(UNIT_Y_PTR + (<usize>i << 2), 0.0);
    store<f32>(UNIT_HP_PTR + (<usize>i << 2), 0.0);
    store<i32>(UNIT_ROLE_PTR + (<usize>i << 2), ROLE_SUPPRESS);
    store<i32>(UNIT_ACTIVE_PTR + (<usize>i << 2), 0);
    store<i32>(UNIT_TYPE_PTR + (<usize>i << 2), 0);
  }
}

export function directorUpdateStress(
  playerHp: f32,
  ammoRatio: f32,
  dmgTaken: f32,
  nearThreats: i32,
  dt: f32
): f32 {
  const hpStress: f32 = clampF32(1.0 - playerHp, 0.0, 1.0);
  const ammoStress: f32 = clampF32((1.0 - ammoRatio) * 0.65, 0.0, 0.65);
  const hitStress: f32 = clampF32(dmgTaken * 2.4, 0.0, 1.0);
  const proxStress: f32 = clampF32(<f32>nearThreats * 0.16, 0.0, 0.8);

  const instant: f32 = clampF32(
    0.32 * hpStress + 0.28 * hitStress + 0.25 * proxStress + 0.15 * ammoStress,
    0.0,
    1.0
  );

  const oldVal = load<f32>(STRESS_BUF_PTR + (<usize>gStressWinIdx << 2));
  gStressWinSum = gStressWinSum - oldVal + instant;
  store<f32>(STRESS_BUF_PTR + (<usize>gStressWinIdx << 2), instant);
  gStressWinIdx = (gStressWinIdx + 1) & (STRESS_WIN - 1);
  const maStress = gStressWinSum / <f32>STRESS_WIN;

  const riseAlpha: f32 = clampF32(dt * 2.2, 0.01, 0.5);
  const decayAlpha: f32 = clampF32(dt * 0.35, 0.005, 0.2);
  const alphaF = instant > gStressFast ? riseAlpha : decayAlpha;
  gStressFast = gStressFast * (1.0 - alphaF) + instant * alphaF;
  gStressSlow = gStressSlow * (1.0 - decayAlpha) + maStress * decayAlpha;

  return clampF32(0.55 * gStressFast + 0.45 * gStressSlow, 0.0, 1.0);
}

export function directorStepFSM(stress: f32, dt: f32): void {
  gPhaseTimer += dt;

  if (gPhase == PHASE_BUILD_UP) {
    gSpawnBudget = clampF32(gSpawnBudget + dt * 1.4, 0.0, 26.0);
    if (stress >= 0.56 || (gPhaseTimer >= 12.0 && gSpawnBudget >= 14.0)) {
      gPhase = PHASE_PEAK;
      gPhaseTimer = 0.0;
      gPeakCount++;
    }
  } else if (gPhase == PHASE_PEAK) {
    gSpawnBudget = clampF32(gSpawnBudget + dt * 1.8, 0.0, 32.0);
    if ((stress >= 0.78 && gPhaseTimer >= 5.0) || gPhaseTimer >= 14.0) {
      gPhase = PHASE_SUSTAIN_PEAK;
      gPhaseTimer = 0.0;
    }
  } else if (gPhase == PHASE_SUSTAIN_PEAK) {
    if (gPhaseTimer >= 4.5 || stress >= 0.90) {
      gPhase = PHASE_RELAX;
      gPhaseTimer = 0.0;
      gSpawnBudget = 0.0;
      gRelaxCount++;
    }
  } else {
    gSpawnBudget = 0.0;
    if ((stress <= 0.34 && gPhaseTimer >= 6.0) || gPhaseTimer >= 11.0) {
      gPhase = PHASE_BUILD_UP;
      gPhaseTimer = 0.0;
      gSpawnBudget = 10.0;
    }
  }
}

@inline
function spawnCost(unitType: i32): f32 {
  if (unitType == 2) return 4.5;
  if (unitType == 3) return 3.5;
  if (unitType == 1) return 2.5;
  return 2.0;
}

export function directorSpawnAndUpdateSquad(
  playerX: f32,
  playerY: f32,
  playerYaw: f32,
  playerDps: f32,
  dt: f32
): void {
  let alive: i32 = 0;
  let closestDistSq: f32 = 1e9;
  let closestIdx: i32 = -1;

  for (let i: i32 = 0; i < MAX_SQUAD; i++) {
    if (load<i32>(UNIT_ACTIVE_PTR + (<usize>i << 2)) == 0) continue;
    const ux = load<f32>(UNIT_X_PTR + (<usize>i << 2));
    const uy = load<f32>(UNIT_Y_PTR + (<usize>i << 2));
    const dx = ux - playerX;
    const dy = uy - playerY;
    const d2 = dx * dx + dy * dy;
    if (d2 < closestDistSq) {
      closestDistSq = d2;
      closestIdx = i;
    }
    alive++;
  }

  if (closestIdx >= 0 && playerDps > 0.0) {
    let hp = load<f32>(UNIT_HP_PTR + (<usize>closestIdx << 2)) - playerDps * dt;
    if (hp <= 0.0) {
      store<i32>(UNIT_ACTIVE_PTR + (<usize>closestIdx << 2), 0);
      store<f32>(UNIT_HP_PTR + (<usize>closestIdx << 2), 0.0);
      alive--;
    } else {
      store<f32>(UNIT_HP_PTR + (<usize>closestIdx << 2), hp);
    }
  }

  let desiredCap: i32 = 0;
  if (gPhase == PHASE_BUILD_UP) desiredCap = 6;
  else if (gPhase == PHASE_PEAK) desiredCap = 10;
  else if (gPhase == PHASE_SUSTAIN_PEAK) desiredCap = 7;

  if (gPhase != PHASE_RELAX && alive < desiredCap) {
    for (let i: i32 = 0; i < MAX_SQUAD && alive < desiredCap; i++) {
      if (load<i32>(UNIT_ACTIVE_PTR + (<usize>i << 2)) != 0) continue;
      const utype: i32 = <i32>(nextRand() & 3);
      const cost = spawnCost(utype);
      if (gSpawnBudget < cost) continue;

      gSpawnBudget -= cost;
      const ang = playerYaw + (randF32() - 0.5) * 2.6;
      const dist: f32 = 14.0 + randF32() * 10.0;
      store<f32>(UNIT_X_PTR + (<usize>i << 2), playerX + Mathf.cos(ang) * dist);
      store<f32>(UNIT_Y_PTR + (<usize>i << 2), playerY + Mathf.sin(ang) * dist);
      store<f32>(UNIT_HP_PTR + (<usize>i << 2), utype == 2 ? 160.0 : 90.0);
      store<i32>(UNIT_TYPE_PTR + (<usize>i << 2), utype);
      store<i32>(UNIT_ACTIVE_PTR + (<usize>i << 2), 1);
      alive++;
    }
  }

  gActiveCount = alive;

  const fwdX = Mathf.cos(playerYaw);
  const fwdY = Mathf.sin(playerYaw);
  const rightX = -fwdY;
  const rightY = fwdX;

  let countSuppress: i32 = 0;
  let countFlankL: i32 = 0;
  let countFlankR: i32 = 0;
  let countRush: i32 = 0;

  for (let i: i32 = 0; i < MAX_SQUAD; i++) {
    if (load<i32>(UNIT_ACTIVE_PTR + (<usize>i << 2)) == 0) continue;
    let ux = load<f32>(UNIT_X_PTR + (<usize>i << 2));
    let uy = load<f32>(UNIT_Y_PTR + (<usize>i << 2));
    const utype = load<i32>(UNIT_TYPE_PTR + (<usize>i << 2));

    const relX = ux - playerX;
    const relY = uy - playerY;
    const dist = Mathf.sqrt(relX * relX + relY * relY);
    const side = relX * rightX + relY * rightY;

    let role = ROLE_SUPPRESS;
    if (gPhase == PHASE_RELAX) {
      role = ROLE_OVERWATCH;
    } else if (utype == 3) {
      role = ROLE_OVERWATCH;
    } else if (utype == 2 && (gPhase == PHASE_PEAK || gPhase == PHASE_SUSTAIN_PEAK) && countRush < 3) {
      role = ROLE_RUSH;
      countRush++;
    } else if (side < -1.5 && countFlankL < 3) {
      role = ROLE_FLANK_LEFT;
      countFlankL++;
    } else if (side > 1.5 && countFlankR < 3) {
      role = ROLE_FLANK_RIGHT;
      countFlankR++;
    } else if (countSuppress < 4) {
      role = ROLE_SUPPRESS;
      countSuppress++;
    } else if (countFlankL <= countFlankR) {
      role = ROLE_FLANK_LEFT;
      countFlankL++;
    } else {
      role = ROLE_FLANK_RIGHT;
      countFlankR++;
    }

    store<i32>(UNIT_ROLE_PTR + (<usize>i << 2), role);

    let targetDist: f32 = 10.0;
    let targetAngle: f32 = playerYaw;
    let speed: f32 = 3.2;

    if (role == ROLE_RUSH) {
      targetDist = 3.2;
      speed = 4.6;
    } else if (role == ROLE_FLANK_LEFT) {
      targetDist = 6.5;
      targetAngle = playerYaw - 1.35;
      speed = 4.2;
    } else if (role == ROLE_FLANK_RIGHT) {
      targetDist = 6.5;
      targetAngle = playerYaw + 1.35;
      speed = 4.2;
    } else if (role == ROLE_OVERWATCH) {
      targetDist = 17.5;
      speed = 2.4;
    } else {
      targetDist = 11.0;
      speed = 2.8;
    }

    const goalX = playerX + Mathf.cos(targetAngle) * targetDist;
    const goalY = playerY + Mathf.sin(targetAngle) * targetDist;
    const gx = goalX - ux;
    const gy = goalY - uy;
    const glen = Mathf.sqrt(gx * gx + gy * gy);
    if (glen > 0.1) {
      const step = Mathf.min(glen, speed * dt);
      ux += (gx / glen) * step;
      uy += (gy / glen) * step;
    }
    if (dist < 2.0 && dist > 0.01) {
      ux = playerX + (relX / dist) * 2.0;
      uy = playerY + (relY / dist) * 2.0;
    }

    store<f32>(UNIT_X_PTR + (<usize>i << 2), ux);
    store<f32>(UNIT_Y_PTR + (<usize>i << 2), uy);
  }
}

@inline
export function getUnitRole(i: i32): i32 {
  return load<i32>(UNIT_ROLE_PTR + (<usize>i << 2));
}

@inline
export function getUnitX(i: i32): f32 {
  return load<f32>(UNIT_X_PTR + (<usize>i << 2));
}

@inline
export function getUnitY(i: i32): f32 {
  return load<f32>(UNIT_Y_PTR + (<usize>i << 2));
}

@inline
export function getUnitActive(i: i32): i32 {
  return load<i32>(UNIT_ACTIVE_PTR + (<usize>i << 2));
}
