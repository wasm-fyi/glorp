import {
  MAX_ORIGINS,
  STATE_CLOSED,
  STATE_HALF_OPEN,
  STATE_OPEN,
  allowRequest,
  getAllowed,
  getFailureCount,
  getOpenUntil,
  getRecoveries,
  getRejected,
  getSampleCount,
  getState,
  getTrips,
  initOrigin,
  recordOutcome,
} from "./breaker";

@inline
function fnv1a64u32(h: u64, v: u32): u64 {
  for (let s: u32 = 0; s < 32; s += 8) {
    h ^= <u64>((v >> s) & 0xff);
    h *= 1099511628211;
  }
  return h;
}

function verifyCircuitBreakerInvariants(): bool {
  initOrigin(0, 0x123456789abcdef0);

  // 1. Feed 15 successes and 1 failure (< 50% threshold with minSamples=16) -> stays CLOSED
  for (let i: i32 = 0; i < 15; i++) {
    if (!allowRequest(0, 1000, 3)) return false;
    recordOutcome(0, true, 1000, 16, 50, 3, 200, 5000);
  }
  if (!allowRequest(0, 1000, 3)) return false;
  recordOutcome(0, false, 1000, 16, 50, 3, 200, 5000);
  if (getState(0) != STATE_CLOSED || getFailureCount(0) != 1 || getSampleCount(0) != 16) return false;

  // 2. Push 15 more failures -> 16/31 > 50% -> trips to OPEN
  for (let i: i32 = 0; i < 15; i++) {
    if (getState(0) != STATE_CLOSED) break;
    allowRequest(0, 1010, 3);
    recordOutcome(0, false, 1010, 16, 50, 3, 200, 5000);
  }
  if (getState(0) != STATE_OPEN) return false;

  // 3. Before cooldown expires, requests must fast-fail
  const openUntil = getOpenUntil(0);
  if (openUntil <= 1010 || openUntil > 1210) return false;
  if (allowRequest(0, openUntil - 1, 3)) return false;

  // 4. After cooldown expires -> transitions to HALF_OPEN; 1 failed probe re-trips with doubled backoff
  if (!allowRequest(0, openUntil, 3)) return false;
  if (getState(0) != STATE_HALF_OPEN) return false;
  recordOutcome(0, false, openUntil, 16, 50, 3, 200, 5000);
  if (getState(0) != STATE_OPEN || getTrips(0) != 2) return false;

  // 5. After second cooldown expires -> 3 successful probes recover to CLOSED
  const openUntil2 = getOpenUntil(0);
  for (let p: i32 = 0; p < 3; p++) {
    if (!allowRequest(0, openUntil2 + <u64>p, 3)) return false;
    recordOutcome(0, true, openUntil2 + <u64>p, 16, 50, 3, 200, 5000);
  }
  if (getState(0) != STATE_CLOSED || getRecoveries(0) != 1) return false;

  return true;
}

export function benchmark(): u64 {
  if (!verifyCircuitBreakerInvariants()) {
    return 0xDEAD0001;
  }

  for (let o: i32 = 0; o < MAX_ORIGINS; o++) {
    initOrigin(o, 0x9e3779b97f4a7c15 ^ (<u64>o * 0xbf58476d1ce4e5b9));
  }

  let rng: u64 = 0xd1b54a32d192ed03;
  let h: u64 = 14695981039346656037;
  let nowMs: u64 = 10000;

  // Simulate 8,192 edge proxy requests across 16 upstream origins with periodic brownouts
  for (let step: u32 = 0; step < 8192; step++) {
    rng = rng * 6364136223846793005 + 1442695040888963407;
    nowMs += 2 + ((rng >> 24) & 15);

    const originId: i32 = <i32>((rng >> 32) & 15);
    const allowed = allowRequest(originId, nowMs, 4);

    if (allowed) {
      // Simulate origin health: origins experience localized outage windows
      const phase = (step + <u32>originId * 137) & 1023;
      const inOutage = phase >= 256 && phase < 480;
      const roll = <u32>((rng >> 40) % 100);
      const failPct: u32 = inOutage ? 72 : 6;
      const ok = roll >= failPct;

      recordOutcome(originId, ok, nowMs, 16, 45, 3, 250, 8000);
    }

    const packed: u32 =
      (<u32>originId) |
      (allowed ? 16 : 0) |
      (getState(originId) << 5) |
      ((getFailureCount(originId) & 63) << 8) |
      ((getTrips(originId) & 255) << 16);
    h = fnv1a64u32(h, packed);
  }

  for (let o: i32 = 0; o < MAX_ORIGINS; o++) {
    h = fnv1a64u32(h, getAllowed(o));
    h = fnv1a64u32(h, getRejected(o));
    h = fnv1a64u32(h, getTrips(o));
    h = fnv1a64u32(h, getRecoveries(o));
    h = fnv1a64u32(h, getState(o));
  }
  return h;
}
