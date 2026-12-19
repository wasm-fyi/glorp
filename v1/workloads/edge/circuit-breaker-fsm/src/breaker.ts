export const STATE_CLOSED: u32 = 0;
export const STATE_OPEN: u32 = 1;
export const STATE_HALF_OPEN: u32 = 2;

export const MAX_ORIGINS: i32 = 16;

// Stride 64 bytes per origin stored in static memory.data buffer
const STRIDE: usize = 64;
const POOL_PTR: usize = memory.data(16 * 64);

// Field offsets within each 64-byte origin record:
//  0: u64 rollingMask (bit i = 1 if failure, 0 if success)
//  8: u64 openUntilMs
// 16: u64 prngState (for deterministic jitter)
// 24: u32 state (0=Closed, 1=Open, 2=HalfOpen)
// 28: u32 windowPos (0..63)
// 32: u32 sampleCount (0..64)
// 36: u32 consecutiveTrips
// 40: u32 halfOpenProbesActive
// 44: u32 halfOpenSuccesses
// 48: u32 totalAllowed
// 52: u32 totalRejected
// 56: u32 totalTrips
// 60: u32 totalRecoveries

@inline
function basePtr(id: i32): usize {
  return POOL_PTR + (<usize>id) * STRIDE;
}

@inline
function nextJitterRand(id: i32): u64 {
  const p = basePtr(id);
  let x = load<u64>(p + 16) + 0x9e3779b97f4a7c15;
  store<u64>(p + 16, x);
  x = (x ^ (x >> 30)) * 0xbf58476d1ce4e5b9;
  x = (x ^ (x >> 27)) * 0x94d049bb133111eb;
  return x ^ (x >> 31);
}

export function initOrigin(id: i32, seed: u64): void {
  const p = basePtr(id);
  store<u64>(p + 0, 0);
  store<u64>(p + 8, 0);
  store<u64>(p + 16, seed ^ ((<u64>id + 1) * 0x517cc1b727220a95));
  store<u32>(p + 24, STATE_CLOSED);
  store<u32>(p + 28, 0);
  store<u32>(p + 32, 0);
  store<u32>(p + 36, 0);
  store<u32>(p + 40, 0);
  store<u32>(p + 44, 0);
  store<u32>(p + 48, 0);
  store<u32>(p + 52, 0);
  store<u32>(p + 56, 0);
  store<u32>(p + 60, 0);
}

export function getState(id: i32): u32 {
  return load<u32>(basePtr(id) + 24);
}

export function getFailureCount(id: i32): u32 {
  return <u32>popcnt<u64>(load<u64>(basePtr(id) + 0));
}

export function getSampleCount(id: i32): u32 {
  return load<u32>(basePtr(id) + 32);
}

export function getOpenUntil(id: i32): u64 {
  return load<u64>(basePtr(id) + 8);
}

export function getAllowed(id: i32): u32 {
  return load<u32>(basePtr(id) + 48);
}

export function getRejected(id: i32): u32 {
  return load<u32>(basePtr(id) + 52);
}

export function getTrips(id: i32): u32 {
  return load<u32>(basePtr(id) + 56);
}

export function getRecoveries(id: i32): u32 {
  return load<u32>(basePtr(id) + 60);
}

export function allowRequest(id: i32, nowMs: u64, halfOpenMaxProbes: u32): bool {
  const p = basePtr(id);
  const st = load<u32>(p + 24);

  if (st == STATE_CLOSED) {
    store<u32>(p + 48, load<u32>(p + 48) + 1);
    return true;
  }

  if (st == STATE_OPEN) {
    const until = load<u64>(p + 8);
    if (nowMs >= until) {
      store<u32>(p + 24, STATE_HALF_OPEN);
      store<u32>(p + 40, 1);
      store<u32>(p + 44, 0);
      store<u32>(p + 48, load<u32>(p + 48) + 1);
      return true;
    }
    store<u32>(p + 52, load<u32>(p + 52) + 1);
    return false;
  }

  // STATE_HALF_OPEN
  const active = load<u32>(p + 40);
  if (active < halfOpenMaxProbes) {
    store<u32>(p + 40, active + 1);
    store<u32>(p + 48, load<u32>(p + 48) + 1);
    return true;
  }
  store<u32>(p + 52, load<u32>(p + 52) + 1);
  return false;
}

function tripOpen(id: i32, nowMs: u64, baseBackoffMs: u64, maxBackoffMs: u64): void {
  const p = basePtr(id);
  const trips = load<u32>(p + 36);
  const shift: u64 = trips < 10 ? <u64>trips : 10;
  let expBackoff = baseBackoffMs << shift;
  if (expBackoff > maxBackoffMs) expBackoff = maxBackoffMs;

  // Equal jitter: half deterministic + random half in [0, expBackoff/2]
  const half = expBackoff >> 1;
  const r = nextJitterRand(id);
  const jitter = half > 0 ? (r % (half + 1)) : 0;
  const cooldown = half + jitter;

  store<u64>(p + 8, nowMs + cooldown);
  store<u32>(p + 24, STATE_OPEN);
  store<u32>(p + 36, trips + 1);
  store<u32>(p + 40, 0);
  store<u32>(p + 44, 0);
  store<u32>(p + 56, load<u32>(p + 56) + 1);
}

export function recordOutcome(
  id: i32,
  success: bool,
  nowMs: u64,
  minSamples: u32,
  failThresholdPct: u32,
  halfOpenRequiredSuccesses: u32,
  baseBackoffMs: u64,
  maxBackoffMs: u64
): void {
  const p = basePtr(id);
  const st = load<u32>(p + 24);

  if (st == STATE_HALF_OPEN) {
    const active = load<u32>(p + 40);
    if (active > 0) store<u32>(p + 40, active - 1);

    if (!success) {
      tripOpen(id, nowMs, baseBackoffMs, maxBackoffMs);
      return;
    }

    const succ = load<u32>(p + 44) + 1;
    store<u32>(p + 44, succ);
    if (succ >= halfOpenRequiredSuccesses) {
      // Recover to CLOSED and clear rolling bitmask
      store<u64>(p + 0, 0);
      store<u32>(p + 24, STATE_CLOSED);
      store<u32>(p + 28, 0);
      store<u32>(p + 32, 0);
      store<u32>(p + 36, 0);
      store<u32>(p + 40, 0);
      store<u32>(p + 44, 0);
      store<u32>(p + 60, load<u32>(p + 60) + 1);
    }
    return;
  }

  if (st == STATE_CLOSED) {
    const pos = load<u32>(p + 28);
    const bit: u64 = (<u64>1) << (<u64>pos);
    let mask = load<u64>(p + 0);
    if (success) {
      mask &= ~bit;
    } else {
      mask |= bit;
    }
    store<u64>(p + 0, mask);
    store<u32>(p + 28, (pos + 1) & 63);

    let samples = load<u32>(p + 32);
    if (samples < 64) {
      samples += 1;
      store<u32>(p + 32, samples);
    }

    if (samples >= minSamples) {
      const fails = <u32>popcnt<u64>(mask);
      if (fails * 100 >= failThresholdPct * samples) {
        tripOpen(id, nowMs, baseBackoffMs, maxBackoffMs);
      }
    }
  }
}
