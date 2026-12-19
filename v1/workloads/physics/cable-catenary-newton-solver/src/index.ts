import {
  evalCatenaryY,
  solHorizTension,
  solIters,
  solLeftVert,
  solLowX,
  solLowY,
  solMaxTension,
  solMidSag,
  solParamA,
  solRightVert,
  solveCatenarySpan,
} from "./catenary";

function mix64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 1099511628211;
  h ^= h >> 33;
  h *= 0xff51afd7ed558ccd;
  h ^= h >> 33;
  return h;
}

function quantizeF64(x: f64, scale: f64): u64 {
  const q = i64(Math.round(x * scale));
  return u64(q);
}

export function benchmark(): u64 {
  let h: u64 = 14695981039346656037;

  // Sweep 32 spans: overhead ACSR transmission lines, mountain river crossings, and mooring chains
  for (let i: i32 = 0; i < 32; i++) {
    const fi = f64(i);
    const span = 120.0 + fi * 24.0;
    const elev = ((i & 3) == 0 ? 0.0 : (fi - 15.0) * 3.8);
    const chord = Math.sqrt(span * span + elev * elev);
    // Slack ratio varies from taut 0.4% to deep-sag 14% mooring chain
    const slackFrac = 0.004 + 0.0042 * fi;
    const len = chord * (1.0 + slackFrac);
    const weightPerM = (i & 1) == 0 ? 15.8 : 42.5;

    if (!solveCatenarySpan(span, elev, len, weightPerM)) {
      return 0xDEAD000500000001;
    }

    h = mix64(h, u64(solIters));
    h = mix64(h, quantizeF64(solParamA, 10000.0));
    h = mix64(h, quantizeF64(solHorizTension, 100.0));
    h = mix64(h, quantizeF64(solMaxTension, 100.0));
    h = mix64(h, quantizeF64(solLeftVert, 100.0));
    h = mix64(h, quantizeF64(solRightVert, 100.0));
    h = mix64(h, quantizeF64(solMidSag, 10000.0));
    h = mix64(h, quantizeF64(solLowY, 10000.0));

    // Sample 8 interior profile elevations along the span
    for (let k: i32 = 1; k <= 8; k++) {
      const x = span * (f64(k) / 9.0);
      h = mix64(h, quantizeF64(evalCatenaryY(x), 10000.0));
    }
  }

  return h;
}
