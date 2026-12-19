// Black-Scholes-Merton pricing, cumulative normal CDF (Cody rational erfc), and Greeks.

const INV_SQRT_2PI: f64 = 0.39894228040143267794;
const INV_SQRT_2: f64 = 0.70710678118654752440;
const SQRT_PI_INV: f64 = 0.56418958354775628695;

// Scratch output globals (avoids heap allocations under --runtime stub)
export let bsPrice: f64 = 0.0;
export let bsVega: f64 = 0.0;
export let bsDelta: f64 = 0.0;
export let bsGamma: f64 = 0.0;
export let bsVolga: f64 = 0.0;

/**
 * High-precision complementary error function erfc(x) via Cody's Chebyshev rational approximation.
 * Accurate across all real inputs, including deep ITM/OTM tail regions.
 */
@inline
function erfcCody(xIn: f64): f64 {
  const x: f64 = xIn < 0.0 ? -xIn : xIn;
  let res: f64;

  if (x <= 0.46875) {
    const y: f64 = x * x;
    const p: f64 = ((((3.16112374387056560e0 * y + 1.13864154151050156e2) * y + 3.77485237685302021e2) * y + 3.20937758913846947e3) * y + 1.85777706184603153e-1);
    const q: f64 = ((((2.36012909523441209e1 * y + 2.44024637934444173e2) * y + 1.28261652607737228e3) * y + 2.84423683343917062e3) * y + 1.0);
    const erfVal: f64 = x * p / q;
    res = 1.0 - erfVal;
  } else if (x <= 4.0) {
    const p: f64 = (((((((5.64188496988670089e-1 * x + 8.88314979438837594e0) * x + 6.61191906371416295e1) * x + 2.98635138197400131e2) * x + 8.81952221241769090e2) * x + 1.71204761263407058e3) * x + 2.05107837782607147e3) * x + 1.23033935479799725e3) * x + 2.15311535474403846e-8;
    const q: f64 = (((((((1.57449261107098347e1 * x + 1.17693950891312499e2) * x + 5.37181101862009858e2) * x + 1.62138957456669019e3) * x + 3.29079923573345963e3) * x + 4.36261909014324716e3) * x + 3.43936767414372164e3) * x + 1.23033935480374942e3);
    // Split x to reduce exp(-x*x) rounding error
    const xsq: f64 = Math.floor(x * 16.0) / 16.0;
    const del: f64 = (x - xsq) * (x + xsq);
    res = (p / q) * Math.exp(-xsq * xsq) * Math.exp(-del);
  } else {
    if (x >= 26.5) {
      res = 0.0;
    } else {
      const y: f64 = 1.0 / (x * x);
      const p: f64 = ((((1.63153871373020978e-2 * y + 3.05326634961232344e-1) * y + 3.60344899949804439e-1) * y + 1.25781726111229246e-1) * y + 1.60837851487422766e-2) * y + 6.58749161529837803e-4;
      const q: f64 = ((((2.56852019228982231e-2 * y + 1.87295284992346047e0) * y + 5.27905102951428412e0) * y + 6.05183413124413191e0) * y + 2.33520497626869185e0) * y + 1.0;
      const xsq: f64 = Math.floor(x * 16.0) / 16.0;
      const del: f64 = (x - xsq) * (x + xsq);
      res = Math.exp(-xsq * xsq) * Math.exp(-del) * (SQRT_PI_INV - y * (p / q)) / x;
    }
  }

  return xIn < 0.0 ? 2.0 - res : res;
}

@inline
export function normCdf(x: f64): f64 {
  return 0.5 * erfcCody(-x * INV_SQRT_2);
}

@inline
export function normPdf(x: f64): f64 {
  return INV_SQRT_2PI * Math.exp(-0.5 * x * x);
}

export function evaluateBSM(
  isCall: bool,
  spot: f64,
  strike: f64,
  expiry: f64,
  rate: f64,
  divYield: f64,
  sigma: f64
): void {
  const sqrtT: f64 = Math.sqrt(expiry);
  const volSqrtT: f64 = sigma * sqrtT;
  const dfR: f64 = Math.exp(-rate * expiry);
  const dfQ: f64 = Math.exp(-divYield * expiry);

  if (volSqrtT <= 1e-15) {
    const fwdCall: f64 = spot * dfQ - strike * dfR;
    if (isCall) {
      bsPrice = fwdCall > 0.0 ? fwdCall : 0.0;
      bsDelta = fwdCall > 0.0 ? dfQ : 0.0;
    } else {
      bsPrice = fwdCall < 0.0 ? -fwdCall : 0.0;
      bsDelta = fwdCall < 0.0 ? -dfQ : 0.0;
    }
    bsVega = 0.0;
    bsGamma = 0.0;
    bsVolga = 0.0;
    return;
  }

  const d1: f64 = (Math.log(spot / strike) + (rate - divYield + 0.5 * sigma * sigma) * expiry) / volSqrtT;
  const d2: f64 = d1 - volSqrtT;

  const pdfD1: f64 = normPdf(d1);
  const sDfQ: f64 = spot * dfQ;
  const kDfR: f64 = strike * dfR;

  if (isCall) {
    const nd1: f64 = normCdf(d1);
    const nd2: f64 = normCdf(d2);
    bsPrice = sDfQ * nd1 - kDfR * nd2;
    bsDelta = dfQ * nd1;
  } else {
    const nmd1: f64 = normCdf(-d1);
    const nmd2: f64 = normCdf(-d2);
    bsPrice = kDfR * nmd2 - sDfQ * nmd1;
    bsDelta = -dfQ * nmd1;
  }

  bsVega = sDfQ * pdfD1 * sqrtT;
  bsGamma = (dfQ * pdfD1) / (spot * volSqrtT);
  bsVolga = bsVega * (d1 * d2) / sigma;
}
