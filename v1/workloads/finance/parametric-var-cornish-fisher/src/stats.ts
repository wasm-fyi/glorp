// Acklam rational approximation to inverse standard normal CDF Phi^{-1}(p)
// Accurate to < 1.15e-9 across (0, 1).
export function normCdfInv(p: f64): f64 {
  const a1: f64 = -3.969683028665376e+01;
  const a2: f64 =  2.209460984245205e+02;
  const a3: f64 = -2.759285104469687e+02;
  const a4: f64 =  1.383577518672690e+02;
  const a5: f64 = -3.066479806614716e+01;
  const a6: f64 =  2.506628277459239e+00;

  const b1: f64 = -5.447609879822406e+01;
  const b2: f64 =  1.615858368580409e+02;
  const b3: f64 = -1.556989798598866e+02;
  const b4: f64 =  6.680131188771972e+01;
  const b5: f64 = -1.328068155288572e+01;

  const c1: f64 = -7.784894002430293e-03;
  const c2: f64 = -3.223964580411365e-01;
  const c3: f64 = -2.400758277161838e+00;
  const c4: f64 = -2.549732539343734e+00;
  const c5: f64 =  4.374664141464968e+00;
  const c6: f64 =  2.938163982698783e+00;

  const d1: f64 =  7.784695709041462e-03;
  const d2: f64 =  3.224671290700398e-01;
  const d3: f64 =  2.445134137142996e+00;
  const d4: f64 =  3.754408661907416e+00;

  const pLow: f64 = 0.02425;
  const pHigh: f64 = 1.0 - pLow;

  if (p < pLow) {
    const q = Math.sqrt(-2.0 * Math.log(p));
    return (((((c1 * q + c2) * q + c3) * q + c4) * q + c5) * q + c6) /
           ((((d1 * q + d2) * q + d3) * q + d4) * q + 1.0);
  }
  if (p <= pHigh) {
    const q = p - 0.5;
    const r = q * q;
    return (((((a1 * r + a2) * r + a3) * r + a4) * r + a5) * r + a6) * q /
           (((((b1 * r + b2) * r + b3) * r + b4) * r + b5) * r + 1.0);
  }
  const q = Math.sqrt(-2.0 * Math.log(1.0 - p));
  return -(((((c1 * q + c2) * q + c3) * q + c4) * q + c5) * q + c6) /
          ((((d1 * q + d2) * q + d3) * q + d4) * q + 1.0);
}

@inline
export function normPdf(z: f64): f64 {
  return 0.39894228040143267794 * Math.exp(-0.5 * z * z);
}

// Compute asset means, full covariance matrix Sigma (N x N), and portfolio 1st-4th central moments
// using static workspace pointers.
export function computeMoments(
  returnsPtr: usize,
  weightsPtr: usize,
  meansPtr: usize,
  covPtr: usize,
  portRetPtr: usize,
  outMomentsPtr: usize, // [mean, std, skew, excessKurt]
  T: i32,
  N: i32
): void {
  const invT: f64 = 1.0 / <f64>T;

  // 1. Asset sample means
  for (let j: i32 = 0; j < N; j++) {
    let s: f64 = 0.0;
    for (let t: i32 = 0; t < T; t++) {
      s += load<f64>(returnsPtr + (<usize>(t * N + j) << 3));
    }
    store<f64>(meansPtr + (<usize>j << 3), s * invT);
  }

  // 2. Sample covariance matrix Sigma (unbiased T - 1)
  const invTm1: f64 = 1.0 / <f64>(T - 1);
  for (let i: i32 = 0; i < N; i++) {
    const mi = load<f64>(meansPtr + (<usize>i << 3));
    for (let j: i32 = i; j < N; j++) {
      const mj = load<f64>(meansPtr + (<usize>j << 3));
      let acc: f64 = 0.0;
      for (let t: i32 = 0; t < T; t++) {
        const ri = load<f64>(returnsPtr + (<usize>(t * N + i) << 3)) - mi;
        const rj = load<f64>(returnsPtr + (<usize>(t * N + j) << 3)) - mj;
        acc += ri * rj;
      }
      const c = acc * invTm1;
      store<f64>(covPtr + (<usize>(i * N + j) << 3), c);
      store<f64>(covPtr + (<usize>(j * N + i) << 3), c);
    }
  }

  // 3. Portfolio return series r_p[t] = sum_j w_j * r[t, j]
  let meanP: f64 = 0.0;
  for (let t: i32 = 0; t < T; t++) {
    let rp: f64 = 0.0;
    for (let j: i32 = 0; j < N; j++) {
      const wj = load<f64>(weightsPtr + (<usize>j << 3));
      const rij = load<f64>(returnsPtr + (<usize>(t * N + j) << 3));
      rp += wj * rij;
    }
    store<f64>(portRetPtr + (<usize>t << 3), rp);
    meanP += rp;
  }
  meanP *= invT;

  // 4. Central 2nd, 3rd, and 4th moments (with small-sample bias adjustment for skew & excess kurtosis)
  let m2: f64 = 0.0;
  let m3: f64 = 0.0;
  let m4: f64 = 0.0;
  for (let t: i32 = 0; t < T; t++) {
    const d = load<f64>(portRetPtr + (<usize>t << 3)) - meanP;
    const d2 = d * d;
    m2 += d2;
    m3 += d2 * d;
    m4 += d2 * d2;
  }
  const mu2 = m2 * invTm1;
  const stdP = Math.sqrt(mu2 > 1e-18 ? mu2 : 1e-18);

  // Sample Fisher-Pearson skewness and excess kurtosis
  const tf = <f64>T;
  const skew = (tf / ((tf - 1.0) * (tf - 2.0))) * (m3 / (stdP * stdP * stdP));
  const term1 = (tf * (tf + 1.0)) / ((tf - 1.0) * (tf - 2.0) * (tf - 3.0));
  const term2 = (3.0 * (tf - 1.0) * (tf - 1.0)) / ((tf - 2.0) * (tf - 3.0));
  const kurt = term1 * (m4 / (stdP * stdP * stdP * stdP)) - term2;

  store<f64>(outMomentsPtr, meanP);
  store<f64>(outMomentsPtr + 8, stdP);
  store<f64>(outMomentsPtr + 16, skew);
  store<f64>(outMomentsPtr + 24, kurt);
}
