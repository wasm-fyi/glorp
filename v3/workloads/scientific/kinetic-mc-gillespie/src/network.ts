import {
  DEP_COUNT_PTR,
  DEP_LIST_PTR,
  LOG_CAP,
  LOG_CH_PTR,
  LOG_TIME_PTR,
  M2_ACC_PTR,
  MAX_DEPS_PER_RXN,
  MAX_REACTIONS,
  MAX_SPECIES,
  MAX_STOC_PER_RXN,
  MEAN_ACC_PTR,
  PROP_PTR,
  RXN_KIND_PTR,
  RXN_R0_PTR,
  RXN_R1_PTR,
  RXN_RATE_PTR,
  SPECIES_PTR,
  STOIC_COUNT_PTR,
  STOIC_DELTA_PTR,
  STOIC_SP_PTR,
} from "./arena";
import {
  fenwickBuild,
  fenwickSelect,
  fenwickUpdate,
  simdTotalPropensity,
} from "./fenwick";

export const KIND_ZERO: i32 = 0;
export const KIND_UNI: i32 = 1;
export const KIND_BI_DIFF: i32 = 2;
export const KIND_BI_SAME: i32 = 3;
export const KIND_TRIMOL_2X_Y: i32 = 4; // 2X + Y -> ...

export class NetworkBuilder {
  nSpecies: i32 = 0;
  nRxns: i32 = 0;

  reset(nSpecies: i32): void {
    this.nSpecies = nSpecies;
    this.nRxns = 0;
    memory.fill(SPECIES_PTR, 0, <usize>(MAX_SPECIES << 2));
    memory.fill(PROP_PTR, 0, <usize>(MAX_REACTIONS << 3));
    memory.fill(STOIC_COUNT_PTR, 0, <usize>(MAX_REACTIONS << 2));
    memory.fill(DEP_COUNT_PTR, 0, <usize>(MAX_REACTIONS << 2));
  }

  setSpecies(idx: i32, count: i32): void {
    store<i32>(SPECIES_PTR + <usize>(idx << 2), count);
  }

  addReaction(
    kind: i32,
    r0: i32,
    r1: i32,
    rate: f64,
    spA: i32,
    dA: i32,
    spB: i32 = -1,
    dB: i32 = 0
  ): i32 {
    const r = this.nRxns++;
    store<i32>(RXN_KIND_PTR + <usize>(r << 2), kind);
    store<i32>(RXN_R0_PTR + <usize>(r << 2), r0);
    store<i32>(RXN_R1_PTR + <usize>(r << 2), r1);
    store<f64>(RXN_RATE_PTR + <usize>(r << 3), rate);

    let cnt: i32 = 0;
    const base = r * MAX_STOC_PER_RXN;
    if (spA >= 0 && dA != 0) {
      store<i32>(STOIC_SP_PTR + <usize>((base + cnt) << 2), spA);
      store<i32>(STOIC_DELTA_PTR + <usize>((base + cnt) << 2), dA);
      cnt++;
    }
    if (spB >= 0 && dB != 0) {
      store<i32>(STOIC_SP_PTR + <usize>((base + cnt) << 2), spB);
      store<i32>(STOIC_DELTA_PTR + <usize>((base + cnt) << 2), dB);
      cnt++;
    }
    store<i32>(STOIC_COUNT_PTR + <usize>(r << 2), cnt);
    return r;
  }

  buildDependencies(): void {
    for (let r: i32 = 0; r < this.nRxns; r++) {
      let depCnt: i32 = 0;
      const rStoicCnt = load<i32>(STOIC_COUNT_PTR + <usize>(r << 2));
      const rBase = r * MAX_STOC_PER_RXN;

      for (let q: i32 = 0; q < this.nRxns; q++) {
        const qR0 = load<i32>(RXN_R0_PTR + <usize>(q << 2));
        const qR1 = load<i32>(RXN_R1_PTR + <usize>(q << 2));
        let depends = false;
        for (let k: i32 = 0; k < rStoicCnt; k++) {
          const sp = load<i32>(STOIC_SP_PTR + <usize>((rBase + k) << 2));
          if (sp == qR0 || sp == qR1) {
            depends = true;
            break;
          }
        }
        if (depends && depCnt < MAX_DEPS_PER_RXN) {
          store<i32>(
            DEP_LIST_PTR + <usize>((r * MAX_DEPS_PER_RXN + depCnt) << 2),
            q
          );
          depCnt++;
        }
      }
      store<i32>(DEP_COUNT_PTR + <usize>(r << 2), depCnt);
    }
  }
}

export function evalPropensity(r: i32): f64 {
  const kind = load<i32>(RXN_KIND_PTR + <usize>(r << 2));
  const rate = load<f64>(RXN_RATE_PTR + <usize>(r << 3));
  if (kind == KIND_ZERO) return rate;

  const r0 = load<i32>(RXN_R0_PTR + <usize>(r << 2));
  const x0 = load<i32>(SPECIES_PTR + <usize>(r0 << 2));
  if (x0 <= 0) return 0.0;

  if (kind == KIND_UNI) {
    return rate * <f64>x0;
  }
  if (kind == KIND_BI_SAME) {
    if (x0 < 2) return 0.0;
    return rate * 0.5 * <f64>x0 * <f64>(x0 - 1);
  }
  const r1 = load<i32>(RXN_R1_PTR + <usize>(r << 2));
  const x1 = load<i32>(SPECIES_PTR + <usize>(r1 << 2));
  if (x1 <= 0) return 0.0;
  if (kind == KIND_BI_DIFF) {
    return rate * <f64>x0 * <f64>x1;
  }
  // KIND_TRIMOL_2X_Y: 0.5 * x0 * (x0 - 1) * x1
  if (x0 < 2) return 0.0;
  return rate * 0.5 * <f64>x0 * <f64>(x0 - 1) * <f64>x1;
}

class SplitMix64 {
  state: u64;
  constructor(seed: u64) {
    this.state = seed;
  }
  nextU64(): u64 {
    this.state += 0x9e3779b97f4a7c15;
    let z = this.state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
  }
  nextOpen01(): f64 {
    const u = this.nextU64() >> 11;
    return (<f64>u + 0.5) * (1.0 / 9007199254740992.0);
  }
}

export class SimStats {
  eventsFired: i32 = 0;
  finalTime: f64 = 0.0;
  hashAcc: u64 = 0;
}

function mix64(h: u64, x: u64): u64 {
  let z = h ^ x;
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
  return z ^ (z >> 31);
}

export function runGillespieSsa(
  nSpecies: i32,
  nRxns: i32,
  maxEvents: i32,
  tEnd: f64,
  seed: u64
): SimStats {
  memory.fill(MEAN_ACC_PTR, 0, <usize>(nSpecies << 3));
  memory.fill(M2_ACC_PTR, 0, <usize>(nSpecies << 3));

  for (let r: i32 = 0; r < nRxns; r++) {
    store<f64>(PROP_PTR + <usize>(r << 3), evalPropensity(r));
  }
  let a0 = fenwickBuild(nRxns);

  const rng = new SplitMix64(seed);
  let t: f64 = 0.0;
  let step: i32 = 0;

  while (step < maxEvents && t < tEnd && a0 > 1e-12) {
    const u1 = rng.nextOpen01();
    const u2 = rng.nextOpen01();
    const tau = -Math.log(u1) / a0;
    if (t + tau > tEnd) break;

    // Accumulate time-weighted first and second moments before firing
    for (let s: i32 = 0; s < nSpecies; s++) {
      const cnt = <f64>load<i32>(SPECIES_PTR + <usize>(s << 2));
      const mOff = MEAN_ACC_PTR + <usize>(s << 3);
      const m2Off = M2_ACC_PTR + <usize>(s << 3);
      store<f64>(mOff, load<f64>(mOff) + cnt * tau);
      store<f64>(m2Off, load<f64>(m2Off) + cnt * cnt * tau);
    }

    t += tau;
    const target = u2 * a0;
    const rxn = fenwickSelect(nRxns, target);

    const logSlot = step & (LOG_CAP - 1);
    store<i32>(LOG_CH_PTR + <usize>(logSlot << 2), rxn);
    store<f64>(LOG_TIME_PTR + <usize>(logSlot << 3), t);

    // Apply stoichiometry update
    const sCnt = load<i32>(STOIC_COUNT_PTR + <usize>(rxn << 2));
    const sBase = rxn * MAX_STOC_PER_RXN;
    for (let k: i32 = 0; k < sCnt; k++) {
      const sp = load<i32>(STOIC_SP_PTR + <usize>((sBase + k) << 2));
      const delta = load<i32>(STOIC_DELTA_PTR + <usize>((sBase + k) << 2));
      const spOff = SPECIES_PTR + <usize>(sp << 2);
      const nextVal = load<i32>(spOff) + delta;
      store<i32>(spOff, nextVal < 0 ? 0 : nextVal);
    }

    // Update dependent propensities via sparse dependency graph + Fenwick tree
    const dCnt = load<i32>(DEP_COUNT_PTR + <usize>(rxn << 2));
    const dBase = rxn * MAX_DEPS_PER_RXN;
    for (let k: i32 = 0; k < dCnt; k++) {
      const depR = load<i32>(DEP_LIST_PTR + <usize>((dBase + k) << 2));
      const newP = evalPropensity(depR);
      a0 += fenwickUpdate(nRxns, depR, newP);
    }

    step++;
    if ((step & 255) == 0) {
      a0 = simdTotalPropensity(nRxns);
    }
  }

  let h = seed;
  h = mix64(h, <u64>step);
  h = mix64(h, <u64><i64>Math.round(t * 1000.0));
  const invT = t > 1e-9 ? 1.0 / t : 1.0;

  // Fold time-averaged species means, Fano factors, and final log tail
  for (let s: i32 = 0; s < nSpecies; s++) {
    const cnt = load<i32>(SPECIES_PTR + <usize>(s << 2));
    const mean = load<f64>(MEAN_ACC_PTR + <usize>(s << 3)) * invT;
    const ex2 = load<f64>(M2_ACC_PTR + <usize>(s << 3)) * invT;
    const variance = Math.max(0.0, ex2 - mean * mean);
    const fano = mean > 1e-6 ? variance / mean : 0.0;
    h = mix64(h, <u64>cnt);
    h = mix64(h, <u64><i64>Math.round(mean * 100.0));
    h = mix64(h, <u64><i64>Math.round(fano * 1000.0));
  }

  const tailCount = step < 32 ? step : 32;
  for (let k: i32 = 0; k < tailCount; k++) {
    const slot = (step - 1 - k) & (LOG_CAP - 1);
    h = mix64(h, <u64>load<i32>(LOG_CH_PTR + <usize>(slot << 2)));
  }

  const stats = new SimStats();
  stats.eventsFired = step;
  stats.finalTime = t;
  stats.hashAcc = h;
  return stats;
}
