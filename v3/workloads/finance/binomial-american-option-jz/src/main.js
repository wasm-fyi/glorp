// Cox-Ross-Rubinstein binomial tree pricer for American put/call options + Delta/Gamma Greeks.
const MAX_STEPS = 128;
const N_OPTIONS = 24;

const values = new Float64Array(MAX_STEPS + 1);
const results = new Float64Array(N_OPTIONS * 3); // price, delta, gamma

function priceAmericanOption(spot, strike, rate, vol, maturity, steps, isPut) {
  const dt = maturity / steps;
  const u = Math.exp(vol * Math.sqrt(dt));
  const d = 1.0 / u;
  const disc = Math.exp(-rate * dt);
  const p = (Math.exp(rate * dt) - d) / (u - d);
  const q = 1.0 - p;

  // Terminal payoffs at step = steps
  let sPow = spot;
  for (let k = 0; k < steps; k++) sPow *= d;
  const uOverD = u * u;

  for (let j = 0; j <= steps; j++) {
    const payoff = isPut ? strike - sPow : sPow - strike;
    values[j] = payoff > 0.0 ? payoff : 0.0;
    sPow *= uOverD;
  }

  let v20 = 0.0;
  let v21 = 0.0;
  let v22 = 0.0;
  let v10 = 0.0;
  let v11 = 0.0;

  // Backward induction with early-exercise boundary check
  for (let i = steps - 1; i >= 0; i--) {
    let curS = spot;
    for (let k = 0; k < i; k++) curS *= d;
    for (let j = 0; j <= i; j++) {
      const hold = disc * (p * values[j + 1] + q * values[j]);
      const ex = isPut ? strike - curS : curS - strike;
      values[j] = ex > hold ? ex : hold;
      curS *= uOverD;
    }
    if (i === 2) {
      v20 = values[0];
      v21 = values[1];
      v22 = values[2];
    } else if (i === 1) {
      v10 = values[0];
      v11 = values[1];
    }
  }

  const price = values[0];
  const sUp = spot * u;
  const sDn = spot * d;
  const delta = (v11 - v10) / (sUp - sDn);
  const dUp = (v22 - v21) / (spot * u * u - spot);
  const dDn = (v21 - v20) / (spot - spot * d * d);
  const gamma = (dUp - dDn) / (0.5 * (spot * u * u - spot * d * d));
  return price * 1000.0 + delta * 100.0 + gamma * 500.0;
}

function __workloadChecksum() {
  let hash = 2166136261 >>> 0;
  for (let i = 0; i < N_OPTIONS; i++) {
    const spot = 85.0 + (i % 6) * 6.5;
    const strike = 90.0 + ((i * 7) % 5) * 5.0;
    const rate = 0.02 + (i % 4) * 0.0125;
    const vol = 0.16 + (i % 5) * 0.06;
    const maturity = 0.25 + (i % 4) * 0.35;
    const steps = 64 + (i % 3) * 32;
    const isPut = (i & 1) === 0 ? 1 : 0;

    const combined = priceAmericanOption(spot, strike, rate, vol, maturity, steps, isPut);
    results[i] = combined;
    const q = Math.floor((combined + 100000.0) * 100.0) | 0;
    hash = Math.imul(hash ^ (q & 0xffff), 16777619) >>> 0;
    hash = Math.imul(hash ^ ((q >>> 16) & 0xffff), 16777619) >>> 0;
  }
  return hash >>> 0;
}


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
