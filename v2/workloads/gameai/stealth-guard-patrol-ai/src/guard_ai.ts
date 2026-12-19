import {
  countWallThickness,
  getNextHop,
  getSectorClaimed,
  getSectorCleared,
  getSectorX,
  getSectorY,
  getWpX,
  getWpY,
  hasLineOfSight,
  isShadowAt,
  isWallAt,
  nearestWaypoint,
  NUM_SECTORS,
  NUM_WAYPOINTS,
  setSectorClaimed,
  setSectorCleared,
} from "./map";

export const NUM_GUARDS: i32 = 16;
export const SOUND_CAP: i32 = 16;

export const STATE_PATROL: i32 = 0;
export const STATE_SUSPICIOUS: i32 = 1;
export const STATE_INVESTIGATE: i32 = 2;
export const STATE_ALERT_COMBAT: i32 = 3;
export const STATE_SEARCH_SECTOR: i32 = 4;

// Guard SoA buffers (16 guards, 16-byte aligned for SIMD128 f32x4!)
const G_X: usize = memory.data(NUM_GUARDS * 4);
const G_Y: usize = memory.data(NUM_GUARDS * 4);
const G_FX: usize = memory.data(NUM_GUARDS * 4); // facing cos
const G_FY: usize = memory.data(NUM_GUARDS * 4); // facing sin
const G_ANGLE: usize = memory.data(NUM_GUARDS * 4);
const G_SUSP: usize = memory.data(NUM_GUARDS * 4);
const G_TIMER: usize = memory.data(NUM_GUARDS * 4);
const G_STATE: usize = memory.data(NUM_GUARDS * 4);
const G_PATROL_WP: usize = memory.data(NUM_GUARDS * 4);
const G_TARGET_WP: usize = memory.data(NUM_GUARDS * 4);
const G_LKP_X: usize = memory.data(NUM_GUARDS * 4);
const G_LKP_Y: usize = memory.data(NUM_GUARDS * 4);
const G_SECTOR: usize = memory.data(NUM_GUARDS * 4);
const G_TRANSITIONS: usize = memory.data(NUM_GUARDS * 4);

// Scratch SIMD output buffers
const SCRATCH_D2: usize = memory.data(NUM_GUARDS * 4);
const SCRATCH_DOT: usize = memory.data(NUM_GUARDS * 4);

// Sound memory ring buffer
const SND_X: usize = memory.data(SOUND_CAP * 4);
const SND_Y: usize = memory.data(SOUND_CAP * 4);
const SND_LOUD: usize = memory.data(SOUND_CAP * 4);
const SND_TICK: usize = memory.data(SOUND_CAP * 4);
let sndHead: i32 = 0;

// Intruder state
export let intruderX: f32 = 2.5;
export let intruderY: f32 = 2.5;
export let intruderSpeed: f32 = 0.14;
export let totalAlerts: u32 = 0;
export let totalSectorsCleared: u32 = 0;

@inline
function wrapAngle(a: f32): f32 {
  const PI: f32 = 3.14159265358979;
  const TWO_PI: f32 = 6.28318530717958;
  let r = a;
  while (r > PI) r -= TWO_PI;
  while (r < -PI) r += TWO_PI;
  return r;
}

@inline
function turnToward(cur: f32, target: f32, maxStep: f32): f32 {
  const diff = wrapAngle(target - cur);
  if (diff > maxStep) return wrapAngle(cur + maxStep);
  if (diff < -maxStep) return wrapAngle(cur - maxStep);
  return wrapAngle(target);
}

export function emitSound(x: f32, y: f32, loudness: f32, tick: i32): void {
  const slot = sndHead & (SOUND_CAP - 1);
  store<f32>(SND_X + <usize>(slot << 2), x);
  store<f32>(SND_Y + <usize>(slot << 2), y);
  store<f32>(SND_LOUD + <usize>(slot << 2), loudness);
  store<i32>(SND_TICK + <usize>(slot << 2), tick);
  sndHead++;
}

export function resetGuards(variant: i32): void {
  sndHead = 0;
  totalAlerts = 0;
  totalSectorsCleared = 0;
  intruderX = variant == 0 ? 2.5 : 28.5;
  intruderY = variant == 0 ? 2.5 : 2.5;

  for (let s = 0; s < SOUND_CAP; s++) {
    store<i32>(SND_TICK + <usize>(s << 2), -1000);
    store<f32>(SND_LOUD + <usize>(s << 2), 0.0);
  }

  for (let g = 0; g < NUM_GUARDS; g++) {
    const wp = (g * 3 + variant * 5) % NUM_WAYPOINTS;
    const gx = getWpX(wp);
    const gy = getWpY(wp);
    const ang = <f32>g * 0.392699;
    store<f32>(G_X + <usize>(g << 2), gx);
    store<f32>(G_Y + <usize>(g << 2), gy);
    store<f32>(G_ANGLE + <usize>(g << 2), ang);
    store<f32>(G_FX + <usize>(g << 2), Mathf.cos(ang));
    store<f32>(G_FY + <usize>(g << 2), Mathf.sin(ang));
    store<f32>(G_SUSP + <usize>(g << 2), 0.0);
    store<i32>(G_TIMER + <usize>(g << 2), 0);
    store<i32>(G_STATE + <usize>(g << 2), STATE_PATROL);
    store<i32>(G_PATROL_WP + <usize>(g << 2), wp);
    store<i32>(G_TARGET_WP + <usize>(g << 2), (wp + 1) % NUM_WAYPOINTS);
    store<f32>(G_LKP_X + <usize>(g << 2), gx);
    store<f32>(G_LKP_Y + <usize>(g << 2), gy);
    store<i32>(G_SECTOR + <usize>(g << 2), -1);
    store<i32>(G_TRANSITIONS + <usize>(g << 2), 0);
  }
}

function setGuardState(g: i32, newState: i32): void {
  const off = <usize>(g << 2);
  const old = load<i32>(G_STATE + off);
  if (old != newState) {
    store<i32>(G_STATE + off, newState);
    store<i32>(G_TRANSITIONS + off, load<i32>(G_TRANSITIONS + off) + 1);
    if (newState == STATE_ALERT_COMBAT) {
      totalAlerts++;
    }
    if (old == STATE_SEARCH_SECTOR) {
      const sec = load<i32>(G_SECTOR + off);
      if (sec >= 0 && getSectorClaimed(sec) == g) {
        setSectorClaimed(sec, -1);
      }
      store<i32>(G_SECTOR + off, -1);
    }
  }
}

function claimNearestSector(g: i32, lkpX: f32, lkpY: f32, tick: i32): i32 {
  let best = -1;
  let bestScore: f32 = 1e9;
  for (let s = 0; s < NUM_SECTORS; s++) {
    const claimed = getSectorClaimed(s);
    if (claimed >= 0 && claimed != g) continue;
    const cleared = getSectorCleared(s);
    if (tick - cleared < 160) continue;
    const dx = getSectorX(s) - lkpX;
    const dy = getSectorY(s) - lkpY;
    const score = dx * dx + dy * dy + <f32>(tick - cleared < 240 ? 25 : 0);
    if (score < bestScore) {
      bestScore = score;
      best = s;
    }
  }
  if (best >= 0) {
    setSectorClaimed(best, g);
    store<i32>(G_SECTOR + <usize>(g << 2), best);
  }
  return best;
}

// SIMD128 f32x4 batch perception pre-pass: computes squared distances and
// normalized dot products against every guard's facing vector.
function batchVisionPrepassSIMD(ix: f32, iy: f32): void {
  const vix = f32x4.splat(ix);
  const viy = f32x4.splat(iy);
  const veps = f32x4.splat(1e-5);

  for (let g = 0; g < NUM_GUARDS; g += 4) {
    const off = <usize>(g << 2);
    const gx = v128.load(G_X + off);
    const gy = v128.load(G_Y + off);
    const fx = v128.load(G_FX + off);
    const fy = v128.load(G_FY + off);

    const dx = f32x4.sub(vix, gx);
    const dy = f32x4.sub(viy, gy);
    const d2 = f32x4.add(f32x4.mul(dx, dx), f32x4.mul(dy, dy));
    const invD = f32x4.div(f32x4.splat(1.0), f32x4.sqrt(f32x4.max(d2, veps)));
    const dot = f32x4.mul(
      f32x4.add(f32x4.mul(dx, fx), f32x4.mul(dy, fy)),
      invD
    );

    v128.store(SCRATCH_D2 + off, d2);
    v128.store(SCRATCH_DOT + off, dot);
  }
}

export function stepIntruder(tick: i32, variant: i32): void {
  // Deterministic infiltration route hitting shadows, sprints, and throwing distraction coins
  const phase: f32 = <f32>tick * 0.035 + <f32>variant * 1.4;
  const tx: f32 = <f32>16.0 + <f32>11.5 * Mathf.sin(phase * <f32>0.85);
  const ty: f32 = <f32>16.0 + <f32>11.0 * Mathf.cos(phase * <f32>0.62);
  const dx: f32 = tx - intruderX;
  const dy: f32 = ty - intruderY;
  const len: f32 = Mathf.sqrt(dx * dx + dy * dy);
  if (len > <f32>0.05) {
    const sprint = (tick % 110) > 78;
    const spd: f32 = sprint ? <f32>0.22 : <f32>0.11;
    const nx: f32 = intruderX + (dx / len) * spd;
    const ny: f32 = intruderY + (dy / len) * spd;
    if (!isWallAt(nx, intruderY)) intruderX = nx;
    if (!isWallAt(intruderX, ny)) intruderY = ny;
    intruderSpeed = spd;
    if (sprint && (tick & 3) == 0) {
      emitSound(intruderX, intruderY, <f32>13.5, tick);
    } else if ((tick % 24) == 0 && !isShadowAt(intruderX, intruderY)) {
      emitSound(intruderX, intruderY, <f32>6.0, tick);
    }
  }

  // Distraction coin throw every 150 ticks
  if (tick == 120 || tick == 290 || tick == 470) {
    const cx: f32 = Mathf.min(Mathf.max(intruderX + <f32>5.5 * Mathf.cos(<f32>tick), <f32>2.5), <f32>29.0);
    const cy: f32 = Mathf.min(Mathf.max(intruderY + <f32>5.5 * Mathf.sin(<f32>tick), <f32>2.5), <f32>29.0);
    if (!isWallAt(cx, cy)) {
      emitSound(cx, cy, <f32>16.5, tick);
    }
  }
}

export function stepGuards(tick: i32): void {
  batchVisionPrepassSIMD(intruderX, intruderY);
  const inShadow = isShadowAt(intruderX, intruderY);
  const shadowScale: f32 = inShadow ? 0.45 : 1.0;

  let broadcastAlert = false;
  let broadcastX: f32 = 0.0;
  let broadcastY: f32 = 0.0;

  for (let g = 0; g < NUM_GUARDS; g++) {
    const off = <usize>(g << 2);
    let gx = load<f32>(G_X + off);
    let gy = load<f32>(G_Y + off);
    let gang = load<f32>(G_ANGLE + off);
    let susp = load<f32>(G_SUSP + off);
    let timer = load<i32>(G_TIMER + off);
    let state = load<i32>(G_STATE + off);

    const d2 = load<f32>(SCRATCH_D2 + off);
    const dot = load<f32>(SCRATCH_DOT + off);

    // 1. Vision cone check (acute cone: cos(28deg)=0.883, r<=14; peripheral: cos(65deg)=0.422, r<=8.5)
    let seesIntruder = false;
    if (d2 <= 196.0 && (dot >= 0.883 || (d2 <= 72.25 && dot >= 0.422))) {
      if (hasLineOfSight(gx, gy, intruderX, intruderY)) {
        seesIntruder = true;
        const dist = Mathf.sqrt(d2);
        const coneGain: f32 = dot >= 0.883 ? 1.0 : 0.48;
        const distGain = Mathf.max(0.18, 1.0 - dist / 15.5);
        susp = Mathf.min(1.2, susp + 0.085 * coneGain * distGain * shadowScale);
        store<f32>(G_LKP_X + off, intruderX);
        store<f32>(G_LKP_Y + off, intruderY);
        timer = 55;
      }
    }

    // 2. Sound memory inspection (recent sounds within last 35 ticks attenuated by walls)
    let bestSoundIdx = -1;
    let bestSoundStrength: f32 = 0.0;
    for (let s = 0; s < SOUND_CAP; s++) {
      const soff = <usize>(s << 2);
      const stick = load<i32>(SND_TICK + soff);
      const age = tick - stick;
      if (age < 0 || age > 35) continue;
      const sx = load<f32>(SND_X + soff);
      const sy = load<f32>(SND_Y + soff);
      const loud = load<f32>(SND_LOUD + soff);
      const sdx = sx - gx;
      const sdy = sy - gy;
      const sdist = Mathf.sqrt(sdx * sdx + sdy * sdy);
      if (sdist > loud) continue;
      const walls = countWallThickness(gx, gy, sx, sy);
      const eff = (loud - sdist) - <f32>walls * 2.1;
      if (eff > 1.2 && eff > bestSoundStrength) {
        bestSoundStrength = eff;
        bestSoundIdx = s;
      }
    }

    if (!seesIntruder) {
      if (bestSoundIdx >= 0 && state != STATE_ALERT_COMBAT) {
        const sx = load<f32>(SND_X + <usize>(bestSoundIdx << 2));
        const sy = load<f32>(SND_Y + <usize>(bestSoundIdx << 2));
        susp = Mathf.min(0.88, susp + 0.032 * Mathf.min(bestSoundStrength, 4.0));
        store<f32>(G_LKP_X + off, sx);
        store<f32>(G_LKP_Y + off, sy);
        if (timer < 30) timer = 30;
      } else {
        // Suspicion decay timer
        if (timer > 0) {
          timer--;
        } else {
          susp = Mathf.max(0.0, susp - 0.012);
        }
      }
    }

    // 3. FSM transitions
    if (susp >= 1.0 && seesIntruder) {
      setGuardState(g, STATE_ALERT_COMBAT);
      broadcastAlert = true;
      broadcastX = intruderX;
      broadcastY = intruderY;
    } else if (state == STATE_ALERT_COMBAT) {
      if (!seesIntruder && timer <= 0) {
        setGuardState(g, STATE_SEARCH_SECTOR);
        claimNearestSector(g, load<f32>(G_LKP_X + off), load<f32>(G_LKP_Y + off), tick);
      }
    } else if (susp >= 0.52) {
      if (state == STATE_PATROL || state == STATE_SUSPICIOUS) {
        setGuardState(g, STATE_INVESTIGATE);
      }
    } else if (susp >= 0.22) {
      if (state == STATE_PATROL) {
        setGuardState(g, STATE_SUSPICIOUS);
      }
    } else if (susp <= 0.02) {
      if (state != STATE_PATROL) {
        setGuardState(g, STATE_PATROL);
      }
    }

    state = load<i32>(G_STATE + off);

    // 4. Steering & movement
    let destX = gx;
    let destY = gy;
    let moveSpd: f32 = 0.09;

    if (state == STATE_PATROL) {
      const wp = load<i32>(G_TARGET_WP + off);
      destX = getWpX(wp);
      destY = getWpY(wp);
      const dx = destX - gx;
      const dy = destY - gy;
      if (dx * dx + dy * dy < 0.45) {
        const nextWp = (wp + 1 + (g & 1)) % NUM_WAYPOINTS;
        store<i32>(G_PATROL_WP + off, wp);
        store<i32>(G_TARGET_WP + off, nextWp);
      }
      moveSpd = 0.09;
    } else if (state == STATE_SUSPICIOUS) {
      // Pause and turn toward stimulus
      const lkpX = load<f32>(G_LKP_X + off);
      const lkpY = load<f32>(G_LKP_Y + off);
      const targetAng = Mathf.atan2(lkpY - gy, lkpX - gx);
      gang = turnToward(gang, targetAng, 0.14);
      moveSpd = 0.03;
      destX = lkpX;
      destY = lkpY;
    } else if (state == STATE_INVESTIGATE || state == STATE_ALERT_COMBAT) {
      const lkpX = load<f32>(G_LKP_X + off);
      const lkpY = load<f32>(G_LKP_Y + off);
      if (hasLineOfSight(gx, gy, lkpX, lkpY)) {
        destX = lkpX;
        destY = lkpY;
      } else {
        const curWp = nearestWaypoint(gx, gy);
        const goalWp = nearestWaypoint(lkpX, lkpY);
        const hop = getNextHop(curWp, goalWp);
        destX = getWpX(hop);
        destY = getWpY(hop);
      }
      moveSpd = state == STATE_ALERT_COMBAT ? 0.19 : 0.13;
      if (state == STATE_INVESTIGATE) {
        const ddx = lkpX - gx;
        const ddy = lkpY - gy;
        if (ddx * ddx + ddy * ddy < 1.2) {
          setGuardState(g, STATE_SEARCH_SECTOR);
          claimNearestSector(g, lkpX, lkpY, tick);
        }
      }
    } else if (state == STATE_SEARCH_SECTOR) {
      let sec = load<i32>(G_SECTOR + off);
      if (sec < 0) {
        sec = claimNearestSector(g, load<f32>(G_LKP_X + off), load<f32>(G_LKP_Y + off), tick);
      }
      if (sec < 0) {
        setGuardState(g, STATE_PATROL);
      } else {
        const sx = getSectorX(sec);
        const sy = getSectorY(sec);
        const ddx = sx - gx;
        const ddy = sy - gy;
        if (ddx * ddx + ddy * ddy < 1.1) {
          // Sweep angle and mark sector cleared
          gang = wrapAngle(gang + 0.22);
          setSectorCleared(sec, tick);
          setSectorClaimed(sec, -1);
          store<i32>(G_SECTOR + off, -1);
          totalSectorsCleared++;
        } else {
          const curWp = nearestWaypoint(gx, gy);
          const hop = getNextHop(curWp, sec);
          destX = hasLineOfSight(gx, gy, sx, sy) ? sx : getWpX(hop);
          destY = hasLineOfSight(gx, gy, sx, sy) ? sy : getWpY(hop);
        }
      }
      moveSpd = 0.12;
    }

    const mdx = destX - gx;
    const mdy = destY - gy;
    const mlen = Mathf.sqrt(mdx * mdx + mdy * mdy);
    if (mlen > 0.08 && moveSpd > 0.0) {
      const targetAng = Mathf.atan2(mdy, mdx);
      gang = turnToward(gang, targetAng, 0.18);
      const nx = gx + (mdx / mlen) * moveSpd;
      const ny = gy + (mdy / mlen) * moveSpd;
      if (!isWallAt(nx, gy)) gx = nx;
      if (!isWallAt(gx, ny)) gy = ny;
    }

    store<f32>(G_X + off, gx);
    store<f32>(G_Y + off, gy);
    store<f32>(G_ANGLE + off, gang);
    store<f32>(G_FX + off, Mathf.cos(gang));
    store<f32>(G_FY + off, Mathf.sin(gang));
    store<f32>(G_SUSP + off, susp);
    store<i32>(G_TIMER + off, timer);
  }

  // Squad alert radio coordination: nearby guards converge toward broadcast LKP
  if (broadcastAlert) {
    for (let g = 0; g < NUM_GUARDS; g++) {
      const off = <usize>(g << 2);
      const gx = load<f32>(G_X + off);
      const gy = load<f32>(G_Y + off);
      const dx = broadcastX - gx;
      const dy = broadcastY - gy;
      if (dx * dx + dy * dy < 169.0) {
        const curSusp = load<f32>(G_SUSP + off);
        if (curSusp < 0.72) {
          store<f32>(G_SUSP + off, 0.72);
          store<f32>(G_LKP_X + off, broadcastX);
          store<f32>(G_LKP_Y + off, broadcastY);
          store<i32>(G_TIMER + off, 40);
          if (load<i32>(G_STATE + off) < STATE_INVESTIGATE) {
            setGuardState(g, STATE_INVESTIGATE);
          }
        }
      }
    }
  }
}

export function hashGuardsState(h_in: u64): u64 {
  let h = h_in;
  const FNV_PRIME: u64 = 1099511628211;
  for (let g = 0; g < NUM_GUARDS; g++) {
    const off = <usize>(g << 2);
    const qx = <u64><i32>(load<f32>(G_X + off) * 100.0);
    const qy = <u64><i32>(load<f32>(G_Y + off) * 100.0);
    const qs = <u64><i32>(load<f32>(G_SUSP + off) * 1000.0);
    const st = <u64>load<i32>(G_STATE + off);
    const tr = <u64>load<i32>(G_TRANSITIONS + off);
    h ^= (qx << 24) ^ (qy << 12) ^ qs ^ (st << 4) ^ tr;
    h *= FNV_PRIME;
  }
  h ^= <u64>totalAlerts;
  h *= FNV_PRIME;
  h ^= <u64>totalSectorsCleared;
  h *= FNV_PRIME;
  return h;
}
