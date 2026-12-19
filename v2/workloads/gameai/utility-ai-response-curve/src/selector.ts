import {
  compensateAndMultiply4,
  CURVE_LINEAR,
  CURVE_LOGISTIC,
  CURVE_LOGIT,
  CURVE_POWER,
  CURVE_STEP,
  evalResponseCurve,
  normalizeInputs4SIMD,
} from "./curves";

export const NUM_NPCS: i32 = 32;
export const NUM_ACTIONS: i32 = 12;
export const BB_DIM: i32 = 8; // hp, ammo, threatDist, threatCount, coverQual, allyNear, stamina, objDanger
export const CONS_PER_ACTION: i32 = 4;

// Action definitions (12 actions x 4 considerations each = 48 considerations)
const ACT_RANK: usize = memory.data(NUM_ACTIONS * 4);
const ACT_WEIGHT: usize = memory.data(NUM_ACTIONS * 4);
const ACT_INERTIA: usize = memory.data(NUM_ACTIONS * 4);

// Consideration table: bb_idx, curve_type, min, inv_span, m, k, c, b (stride = 32 bytes per cons)
const CONS_BB_IDX: usize = memory.data(NUM_ACTIONS * CONS_PER_ACTION * 4);
const CONS_TYPE: usize = memory.data(NUM_ACTIONS * CONS_PER_ACTION * 4);
const CONS_MIN: usize = memory.data(NUM_ACTIONS * CONS_PER_ACTION * 4);
const CONS_INV_SPAN: usize = memory.data(NUM_ACTIONS * CONS_PER_ACTION * 4);
const CONS_M: usize = memory.data(NUM_ACTIONS * CONS_PER_ACTION * 4);
const CONS_K: usize = memory.data(NUM_ACTIONS * CONS_PER_ACTION * 4);
const CONS_C: usize = memory.data(NUM_ACTIONS * CONS_PER_ACTION * 4);
const CONS_B: usize = memory.data(NUM_ACTIONS * CONS_PER_ACTION * 4);

// Per-NPC blackboard & state buffers
const NPC_BB: usize = memory.data(NUM_NPCS * BB_DIM * 4);
const NPC_CUR_ACT: usize = memory.data(NUM_NPCS * 4);
const NPC_ACT_AGE: usize = memory.data(NUM_NPCS * 4);
const NPC_SWITCHES: usize = memory.data(NUM_NPCS * 4);
const NPC_LAST_SCORE: usize = memory.data(NUM_NPCS * 4);
const NPC_COOLDOWNS: usize = memory.data(NUM_NPCS * NUM_ACTIONS * 4);

// 16-byte aligned scratch buffers for SIMD normalization
const SCRATCH_RAW: usize = memory.data(16);
const SCRATCH_NORM: usize = memory.data(16);
const SCRATCH_SCORES: usize = memory.data(16);

@inline
function setCons(
  act: i32,
  slot: i32,
  bbIdx: i32,
  cType: i32,
  minV: f32,
  maxV: f32,
  m: f32,
  k: f32,
  c: f32,
  b: f32
): void {
  const off = <usize>((act * CONS_PER_ACTION + slot) << 2);
  store<i32>(CONS_BB_IDX + off, bbIdx);
  store<i32>(CONS_TYPE + off, cType);
  store<f32>(CONS_MIN + off, minV);
  store<f32>(CONS_INV_SPAN + off, <f32>1.0 / (maxV - minV));
  store<f32>(CONS_M + off, m);
  store<f32>(CONS_K + off, k);
  store<f32>(CONS_C + off, c);
  store<f32>(CONS_B + off, b);
}

@inline
function setActionMeta(act: i32, rank: i32, weight: f32, inertia: f32): void {
  const off = <usize>(act << 2);
  store<i32>(ACT_RANK + off, rank);
  store<f32>(ACT_WEIGHT + off, weight);
  store<f32>(ACT_INERTIA + off, inertia);
}

export function initUtilityCatalog(): void {
  // 0: HealSelf (Rank 4 emergency)
  setActionMeta(0, 4, <f32>1.35, <f32>0.18);
  setCons(0, 0, 0, CURVE_LOGISTIC, <f32>0.0, <f32>100.0, <f32>1.0, <f32>-12.0, <f32>0.32, <f32>0.0);
  setCons(0, 1, 4, CURVE_LINEAR, <f32>0.0, <f32>1.0, <f32>0.65, <f32>1.0, <f32>0.0, <f32>0.35);
  setCons(0, 2, 2, CURVE_LINEAR, <f32>0.0, <f32>40.0, <f32>0.7, <f32>1.0, <f32>0.0, <f32>0.3);
  setCons(0, 3, 6, CURVE_STEP, <f32>0.0, <f32>1.0, <f32>0.8, <f32>1.0, <f32>0.15, <f32>0.2);

  // 1: Flee (Rank 4 critical survival)
  setActionMeta(1, 4, <f32>1.15, <f32>0.22);
  setCons(1, 0, 0, CURVE_POWER, <f32>0.0, <f32>100.0, <f32>1.0, <f32>2.4, <f32>0.0, <f32>0.0);
  setCons(1, 1, 3, CURVE_LOGISTIC, <f32>0.0, <f32>6.0, <f32>1.0, <f32>8.0, <f32>0.45, <f32>0.0);
  setCons(1, 2, 5, CURVE_LINEAR, <f32>0.0, <f32>1.0, <f32>-0.6, <f32>1.0, <f32>0.0, <f32>0.95);
  setCons(1, 3, 6, CURVE_LINEAR, <f32>0.0, <f32>1.0, <f32>0.7, <f32>1.0, <f32>0.0, <f32>0.3);

  // 2: Reload (Rank 3 tactical maintenance)
  setActionMeta(2, 3, <f32>1.25, <f32>0.12);
  setCons(2, 0, 1, CURVE_LOGISTIC, <f32>0.0, <f32>30.0, <f32>1.0, <f32>-14.0, <f32>0.22, <f32>0.0);
  setCons(2, 1, 4, CURVE_LINEAR, <f32>0.0, <f32>1.0, <f32>0.55, <f32>1.0, <f32>0.0, <f32>0.45);
  setCons(2, 2, 2, CURVE_LINEAR, <f32>0.0, <f32>40.0, <f32>0.6, <f32>1.0, <f32>0.0, <f32>0.4);
  setCons(2, 3, 0, CURVE_LINEAR, <f32>0.0, <f32>100.0, <f32>0.5, <f32>1.0, <f32>0.0, <f32>0.5);

  // 3: TakeCover (Rank 3 defense)
  setActionMeta(3, 3, <f32>1.10, <f32>0.16);
  setCons(3, 0, 0, CURVE_LINEAR, <f32>0.0, <f32>100.0, <f32>-0.85, <f32>1.0, <f32>0.0, <f32>1.0);
  setCons(3, 1, 4, CURVE_POWER, <f32>0.0, <f32>1.0, <f32>1.0, <f32>1.4, <f32>0.0, <f32>0.0);
  setCons(3, 2, 3, CURVE_LINEAR, <f32>0.0, <f32>6.0, <f32>0.8, <f32>1.0, <f32>0.0, <f32>0.2);
  setCons(3, 3, 2, CURVE_LOGIT, <f32>0.0, <f32>40.0, <f32>0.7, <f32>1.2, <f32>0.4, <f32>0.2);

  // 4: AttackMelee (Rank 2 combat)
  setActionMeta(4, 2, <f32>1.28, <f32>0.14);
  setCons(4, 0, 2, CURVE_LOGISTIC, <f32>0.0, <f32>40.0, <f32>1.0, <f32>-14.0, <f32>0.18, <f32>0.0);
  setCons(4, 1, 6, CURVE_POWER, <f32>0.0, <f32>1.0, <f32>0.9, <f32>1.1, <f32>0.0, <f32>0.1);
  setCons(4, 2, 0, CURVE_LINEAR, <f32>0.0, <f32>100.0, <f32>0.75, <f32>1.0, <f32>0.0, <f32>0.25);
  setCons(4, 3, 3, CURVE_LINEAR, <f32>0.0, <f32>6.0, <f32>-0.4, <f32>1.0, <f32>0.0, <f32>0.95);

  // 5: AttackRanged (Rank 2 combat)
  setActionMeta(5, 2, <f32>1.20, <f32>0.16);
  setCons(5, 0, 1, CURVE_STEP, <f32>0.0, <f32>30.0, <f32>0.95, <f32>1.0, <f32>0.10, <f32>0.05);
  setCons(5, 1, 2, CURVE_LOGISTIC, <f32>0.0, <f32>40.0, <f32>0.9, <f32>6.0, <f32>0.22, <f32>0.1);
  setCons(5, 2, 3, CURVE_LINEAR, <f32>0.0, <f32>6.0, <f32>0.65, <f32>1.0, <f32>0.0, <f32>0.35);
  setCons(5, 3, 0, CURVE_LINEAR, <f32>0.0, <f32>100.0, <f32>0.6, <f32>1.0, <f32>0.0, <f32>0.4);

  // 6: ThrowGrenade (Rank 2 combat)
  setActionMeta(6, 2, <f32>1.32, <f32>0.08);
  setCons(6, 0, 3, CURVE_LOGISTIC, <f32>0.0, <f32>6.0, <f32>1.0, <f32>9.0, <f32>0.38, <f32>0.0);
  setCons(6, 1, 2, CURVE_POWER, <f32>0.0, <f32>40.0, <f32>0.85, <f32>1.2, <f32>0.0, <f32>0.15);
  setCons(6, 2, 5, CURVE_LINEAR, <f32>0.0, <f32>1.0, <f32>-0.45, <f32>1.0, <f32>0.0, <f32>0.9);
  setCons(6, 3, 4, CURVE_LINEAR, <f32>0.0, <f32>1.0, <f32>0.4, <f32>1.0, <f32>0.0, <f32>0.6);

  // 7: Flank (Rank 2 combat maneuver)
  setActionMeta(7, 2, <f32>1.08, <f32>0.15);
  setCons(7, 0, 6, CURVE_POWER, <f32>0.0, <f32>1.0, <f32>1.0, <f32>1.3, <f32>0.0, <f32>0.0);
  setCons(7, 1, 5, CURVE_LINEAR, <f32>0.0, <f32>1.0, <f32>0.75, <f32>1.0, <f32>0.0, <f32>0.25);
  setCons(7, 2, 2, CURVE_LINEAR, <f32>0.0, <f32>40.0, <f32>-0.5, <f32>1.0, <f32>0.0, <f32>0.95);
  setCons(7, 3, 1, CURVE_LINEAR, <f32>0.0, <f32>30.0, <f32>0.65, <f32>1.0, <f32>0.0, <f32>0.35);

  // 8: SuppressFire (Rank 2 combat support)
  setActionMeta(8, 2, <f32>1.02, <f32>0.14);
  setCons(8, 0, 1, CURVE_LOGISTIC, <f32>0.0, <f32>30.0, <f32>1.0, <f32>8.0, <f32>0.42, <f32>0.0);
  setCons(8, 1, 5, CURVE_STEP, <f32>0.0, <f32>1.0, <f32>0.75, <f32>1.0, <f32>0.35, <f32>0.25);
  setCons(8, 2, 3, CURVE_LINEAR, <f32>0.0, <f32>6.0, <f32>0.7, <f32>1.0, <f32>0.0, <f32>0.3);
  setCons(8, 3, 7, CURVE_LINEAR, <f32>0.0, <f32>1.0, <f32>0.6, <f32>1.0, <f32>0.0, <f32>0.4);

  // 9: CallBackup (Rank 2 tactical)
  setActionMeta(9, 2, <f32>1.05, <f32>0.08);
  setCons(9, 0, 5, CURVE_LINEAR, <f32>0.0, <f32>1.0, <f32>-0.85, <f32>1.0, <f32>0.0, <f32>0.95);
  setCons(9, 1, 7, CURVE_LOGISTIC, <f32>0.0, <f32>1.0, <f32>1.0, <f32>8.0, <f32>0.5, <f32>0.0);
  setCons(9, 2, 3, CURVE_LINEAR, <f32>0.0, <f32>6.0, <f32>0.65, <f32>1.0, <f32>0.0, <f32>0.35);
  setCons(9, 3, 0, CURVE_LINEAR, <f32>0.0, <f32>100.0, <f32>0.45, <f32>1.0, <f32>0.0, <f32>0.45);

  // 10: GuardObjective (Rank 1 ambient/objective)
  setActionMeta(10, 1, <f32>1.15, <f32>0.20);
  setCons(10, 0, 7, CURVE_LOGISTIC, <f32>0.0, <f32>1.0, <f32>1.0, <f32>7.0, <f32>0.35, <f32>0.0);
  setCons(10, 1, 3, CURVE_LINEAR, <f32>0.0, <f32>6.0, <f32>-0.6, <f32>1.0, <f32>0.0, <f32>0.9);
  setCons(10, 2, 0, CURVE_LINEAR, <f32>0.0, <f32>100.0, <f32>0.5, <f32>1.0, <f32>0.0, <f32>0.5);
  setCons(10, 3, 4, CURVE_LINEAR, <f32>0.0, <f32>1.0, <f32>0.5, <f32>1.0, <f32>0.0, <f32>0.5);

  // 11: Patrol (Rank 1 idle fallback)
  setActionMeta(11, 1, <f32>0.90, <f32>0.25);
  setCons(11, 0, 3, CURVE_STEP, <f32>0.0, <f32>6.0, <f32>-0.7, <f32>1.0, <f32>0.18, <f32>0.95);
  setCons(11, 1, 7, CURVE_LINEAR, <f32>0.0, <f32>1.0, <f32>-0.6, <f32>1.0, <f32>0.0, <f32>0.9);
  setCons(11, 2, 6, CURVE_LINEAR, <f32>0.0, <f32>1.0, <f32>0.5, <f32>1.0, <f32>0.0, <f32>0.5);
  setCons(11, 3, 0, CURVE_LINEAR, <f32>0.0, <f32>100.0, <f32>0.4, <f32>1.0, <f32>0.0, <f32>0.6);
}

export function resetNpcs(): void {
  for (let i: i32 = 0; i < NUM_NPCS; i++) {
    const base = <usize>((i * BB_DIM) << 2);
    store<f32>(NPC_BB + base + 0, <f32>(78.0 + <f32>((i * 7) % 22)));
    store<f32>(NPC_BB + base + 4, <f32>(18.0 + <f32>((i * 5) % 12)));
    store<f32>(NPC_BB + base + 8, <f32>(6.0 + <f32>((i * 3) % 28)));
    store<f32>(NPC_BB + base + 12, <f32>1.0 + <f32>(i % 4));
    store<f32>(NPC_BB + base + 16, <f32>(0.25 + <f32>(i % 5) * 0.15));
    store<f32>(NPC_BB + base + 20, <f32>((i & 1) == 0 ? 0.75 : 0.25));
    store<f32>(NPC_BB + base + 24, <f32>0.85);
    store<f32>(NPC_BB + base + 28, <f32>(0.2 + <f32>(i % 4) * 0.2));

    store<i32>(NPC_CUR_ACT + <usize>(i << 2), 11);
    store<i32>(NPC_ACT_AGE + <usize>(i << 2), 0);
    store<i32>(NPC_SWITCHES + <usize>(i << 2), 0);
    store<f32>(NPC_LAST_SCORE + <usize>(i << 2), <f32>0.0);

    for (let a: i32 = 0; a < NUM_ACTIONS; a++) {
      store<i32>(NPC_COOLDOWNS + <usize>((i * NUM_ACTIONS + a) << 2), 0);
    }
  }
}

function scoreActionForNpc(npc: i32, act: i32): f32 {
  const cd = load<i32>(NPC_COOLDOWNS + <usize>((npc * NUM_ACTIONS + act) << 2));
  if (cd > 0) return <f32>0.0;

  const bbBase = <usize>((npc * BB_DIM) << 2);
  const consBase = <usize>((act * CONS_PER_ACTION) << 2);

  for (let s: i32 = 0; s < 4; s++) {
    const bbIdx = load<i32>(CONS_BB_IDX + consBase + <usize>(s << 2));
    store<f32>(SCRATCH_RAW + <usize>(s << 2), load<f32>(NPC_BB + bbBase + <usize>(bbIdx << 2)));
  }

  normalizeInputs4SIMD(
    SCRATCH_RAW,
    CONS_MIN + consBase,
    CONS_INV_SPAN + consBase,
    SCRATCH_NORM
  );

  for (let s: i32 = 0; s < 4; s++) {
    const off = consBase + <usize>(s << 2);
    const nx = load<f32>(SCRATCH_NORM + <usize>(s << 2));
    const cType = load<i32>(CONS_TYPE + off);
    const m = load<f32>(CONS_M + off);
    const k = load<f32>(CONS_K + off);
    const c = load<f32>(CONS_C + off);
    const b = load<f32>(CONS_B + off);
    store<f32>(SCRATCH_SCORES + <usize>(s << 2), evalResponseCurve(cType, nx, m, k, c, b));
  }

  let baseScore = compensateAndMultiply4(SCRATCH_SCORES);
  if (baseScore <= <f32>0.001) return <f32>0.0;

  baseScore *= load<f32>(ACT_WEIGHT + <usize>(act << 2));

  // Apply decaying momentum hysteresis bonus to prevent erratic action thrashing
  const curAct = load<i32>(NPC_CUR_ACT + <usize>(npc << 2));
  if (curAct == act) {
    const age = load<i32>(NPC_ACT_AGE + <usize>(npc << 2));
    const inertia = load<f32>(ACT_INERTIA + <usize>(act << 2));
    const decay = <f32>1.0 / (<f32>1.0 + <f32>age * <f32>0.12);
    baseScore += inertia * decay;
  }
  return baseScore;
}

export function tickNpcSelector(tick: i32): void {
  for (let i: i32 = 0; i < NUM_NPCS; i++) {
    // Decrement cooldowns
    for (let a: i32 = 0; a < NUM_ACTIONS; a++) {
      const cdOff = <usize>((i * NUM_ACTIONS + a) << 2);
      const cd = load<i32>(NPC_COOLDOWNS + cdOff);
      if (cd > 0) store<i32>(NPC_COOLDOWNS + cdOff, cd - 1);
    }

    // Dual-utility selection: find highest rank bucket with utility > threshold (0.18)
    let bestRank: i32 = -1;
    let bestAct: i32 = 11;
    let bestScore: f32 = <f32>-1.0;

    for (let a: i32 = 0; a < NUM_ACTIONS; a++) {
      const rank = load<i32>(ACT_RANK + <usize>(a << 2));
      if (rank < bestRank) continue;
      const sc = scoreActionForNpc(i, a);
      if (sc < <f32>0.16) continue;
      if (rank > bestRank || (rank == bestRank && sc > bestScore)) {
        bestRank = rank;
        bestAct = a;
        bestScore = sc;
      }
    }

    if (bestRank < 0) {
      bestAct = 11;
      bestScore = <f32>0.25;
    }

    const npcOff = <usize>(i << 2);
    const prevAct = load<i32>(NPC_CUR_ACT + npcOff);
    if (bestAct != prevAct) {
      store<i32>(NPC_CUR_ACT + npcOff, bestAct);
      store<i32>(NPC_ACT_AGE + npcOff, 0);
      store<i32>(NPC_SWITCHES + npcOff, load<i32>(NPC_SWITCHES + npcOff) + 1);
      if (bestAct == 6) {
        store<i32>(NPC_COOLDOWNS + <usize>((i * NUM_ACTIONS + 6) << 2), 14);
      } else if (bestAct == 9) {
        store<i32>(NPC_COOLDOWNS + <usize>((i * NUM_ACTIONS + 9) << 2), 18);
      }
    } else {
      store<i32>(NPC_ACT_AGE + npcOff, load<i32>(NPC_ACT_AGE + npcOff) + 1);
    }
    store<f32>(NPC_LAST_SCORE + npcOff, bestScore);

    // Apply tactical feedback to NPC blackboard
    const bbBase = <usize>((i * BB_DIM) << 2);
    let hp = load<f32>(NPC_BB + bbBase + 0);
    let ammo = load<f32>(NPC_BB + bbBase + 4);
    let dist = load<f32>(NPC_BB + bbBase + 8);
    let threats = load<f32>(NPC_BB + bbBase + 12);
    let cover = load<f32>(NPC_BB + bbBase + 16);
    let ally = load<f32>(NPC_BB + bbBase + 20);
    let stam = load<f32>(NPC_BB + bbBase + 24);
    let obj = load<f32>(NPC_BB + bbBase + 28);

    // Combat pressure environment wave
    const wave = Mathf.sin(<f32>tick * <f32>0.09 + <f32>i * <f32>0.4);
    hp -= <f32>1.35 + <f32>0.55 * threats;
    dist = Mathf.max(<f32>2.0, Mathf.min(<f32>38.0, dist + wave * <f32>1.8));
    obj = Mathf.max(<f32>0.0, Mathf.min(<f32>1.0, obj + <f32>0.04 * wave));

    if (bestAct == 0) {
      hp = Mathf.min(<f32>100.0, hp + <f32>22.0);
    } else if (bestAct == 1) {
      dist = Mathf.min(<f32>38.0, dist + <f32>4.5);
      stam = Mathf.max(<f32>0.05, stam - <f32>0.12);
    } else if (bestAct == 2) {
      ammo = <f32>30.0;
    } else if (bestAct == 3) {
      cover = Mathf.min(<f32>1.0, cover + <f32>0.15);
      stam = Mathf.min(<f32>1.0, stam + <f32>0.08);
    } else if (bestAct == 4) {
      stam = Mathf.max(<f32>0.05, stam - <f32>0.10);
      threats = Mathf.max(<f32>0.0, threats - <f32>0.35);
    } else if (bestAct == 5 || bestAct == 8) {
      ammo = Mathf.max(<f32>0.0, ammo - <f32>2.0);
      threats = Mathf.max(<f32>0.0, threats - <f32>0.2);
    } else if (bestAct == 6) {
      threats = Mathf.max(<f32>0.0, threats - <f32>1.2);
    } else if (bestAct == 7) {
      dist = Mathf.max(<f32>2.5, dist - <f32>3.0);
      stam = Mathf.max(<f32>0.05, stam - <f32>0.09);
    } else if (bestAct == 9) {
      ally = Mathf.min(<f32>1.0, ally + <f32>0.45);
    } else {
      stam = Mathf.min(<f32>1.0, stam + <f32>0.10);
    }

    if (hp <= <f32>5.0) {
      // Respawn wave
      hp = <f32>95.0;
      threats = <f32>1.0 + <f32>((tick + i) % 5);
      ammo = <f32>24.0;
    } else if (threats < <f32>0.2 && (tick % 19) == (i % 19)) {
      threats = <f32>2.0 + <f32>(tick % 4);
    }

    store<f32>(NPC_BB + bbBase + 0, hp);
    store<f32>(NPC_BB + bbBase + 4, ammo);
    store<f32>(NPC_BB + bbBase + 8, dist);
    store<f32>(NPC_BB + bbBase + 12, threats);
    store<f32>(NPC_BB + bbBase + 16, cover);
    store<f32>(NPC_BB + bbBase + 20, ally);
    store<f32>(NPC_BB + bbBase + 24, stam);
    store<f32>(NPC_BB + bbBase + 28, obj);
  }
}

export function hashNpcs(hIn: u64): u64 {
  let h = hIn;
  const FNV_PRIME: u64 = 1099511628211;
  for (let i: i32 = 0; i < NUM_NPCS; i++) {
    const off = <usize>(i << 2);
    const act = <u64>load<i32>(NPC_CUR_ACT + off);
    const sw = <u64>load<i32>(NPC_SWITCHES + off);
    const sc = <u64><i32>(load<f32>(NPC_LAST_SCORE + off) * <f32>10000.0);
    const hp = <u64><i32>(load<f32>(NPC_BB + <usize>((i * BB_DIM) << 2)) * <f32>100.0);
    h ^= (act << 20) ^ (sw << 12) ^ sc ^ (hp << 3);
    h *= FNV_PRIME;
  }
  return h;
}
