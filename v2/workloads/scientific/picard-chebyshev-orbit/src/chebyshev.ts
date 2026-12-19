// Chebyshev-Gauss-Lobatto (CGL) collocation matrices & SIMD128 Picard integration operators
// N = 32 degree => N + 1 = 33 CGL nodes (padded to 34 for clean f64x2 SIMD pair alignment)

export const DEG_N: i32 = 32;
export const NODES: i32 = DEG_N + 1; // 33
export const NODES_PAD: i32 = 34;

// T_MAT[j * NODES_PAD + k] = T_k(tau_j) for j=0..32, k=0..32
export const T_MAT_BUF: usize = memory.data(NODES * NODES_PAD * 8);
// C_MAT[k * NODES_PAD + j] = discrete cosine transform weight mapping node values -> Chebyshev coeffs
export const C_MAT_BUF: usize = memory.data(NODES * NODES_PAD * 8);
// TAU_BUF[j] = -cos(j * pi / DEG_N)
export const TAU_BUF: usize = memory.data(NODES_PAD * 8);

export function initChebyshevMatrices(): void {
  const pi: f64 = 3.14159265358979323846;
  const invN: f64 = 1.0 / <f64>DEG_N;

  // Compute CGL nodes tau_j = -cos(j * pi / N)
  for (let j: i32 = 0; j < NODES; j++) {
    const theta = <f64>j * pi * invN;
    const tau = -Math.cos(theta);
    store<f64>(TAU_BUF + <usize>(j * 8), tau);
  }
  store<f64>(TAU_BUF + <usize>(NODES * 8), 0.0);

  // Build T_k(tau_j) via exact recurrence and DCT analysis matrix C_{k,j}
  for (let j: i32 = 0; j < NODES; j++) {
    const tau = load<f64>(TAU_BUF + <usize>(j * 8));
    let tPrev: f64 = 1.0;
    let tCurr: f64 = tau;
    const rowOff = <usize>(j * NODES_PAD * 8);
    store<f64>(T_MAT_BUF + rowOff, 1.0);
    store<f64>(T_MAT_BUF + rowOff + 8, tau);

    for (let k: i32 = 2; k < NODES; k++) {
      const tNext = 2.0 * tau * tCurr - tPrev;
      store<f64>(T_MAT_BUF + rowOff + <usize>(k * 8), tNext);
      tPrev = tCurr;
      tCurr = tNext;
    }
    store<f64>(T_MAT_BUF + rowOff + <usize>(NODES * 8), 0.0);
  }

  // C_{k, j} = (2 / N) * (1 / (c_k * c_j)) * T_k(tau_j)
  // where c_0 = c_N = 2, and c_m = 1 for 0 < m < N (standard CGL discrete orthogonality)
  for (let k: i32 = 0; k < NODES; k++) {
    const ck: f64 = (k == 0 || k == DEG_N) ? 2.0 : 1.0;
    const cRowOff = <usize>(k * NODES_PAD * 8);
    for (let j: i32 = 0; j < NODES; j++) {
      const cj: f64 = (j == 0 || j == DEG_N) ? 2.0 : 1.0;
      const tjk = load<f64>(T_MAT_BUF + <usize>((j * NODES_PAD + k) * 8));
      const w = (2.0 * invN) * tjk / (ck * cj);
      store<f64>(C_MAT_BUF + cRowOff + <usize>(j * 8), w);
    }
    store<f64>(C_MAT_BUF + cRowOff + <usize>(NODES * 8), 0.0);
  }
}

// Compute Chebyshev coefficients gamma[0..NODES-1] from node evaluations f[0..NODES-1]
// using SIMD128 f64x2 inner products.
export function nodesToCoeffs(nodeBuf: usize, coeffBuf: usize): void {
  for (let k: i32 = 0; k < NODES; k++) {
    const cRow = C_MAT_BUF + <usize>(k * NODES_PAD * 8);
    let acc = f64x2.splat(0.0);
    for (let j: i32 = 0; j < NODES_PAD; j += 2) {
      const vc = v128.load(cRow + <usize>(j * 8));
      const vf = v128.load(nodeBuf + <usize>(j * 8));
      acc = f64x2.add(acc, f64x2.mul(vc, vf));
    }
    const sum = f64x2.extract_lane(acc, 0) + f64x2.extract_lane(acc, 1);
    store<f64>(coeffBuf + <usize>(k * 8), sum);
  }
  store<f64>(coeffBuf + <usize>(NODES * 8), 0.0);
}

// Evaluate Chebyshev series y(tau_j) = sum_{k=0..DEG_N} beta_k * T_k(tau_j) at all CGL nodes
// using SIMD128 f64x2 dot products.
export function coeffsToNodes(coeffBuf: usize, nodeBuf: usize): void {
  for (let j: i32 = 0; j < NODES; j++) {
    const tRow = T_MAT_BUF + <usize>(j * NODES_PAD * 8);
    let acc = f64x2.splat(0.0);
    for (let k: i32 = 0; k < NODES_PAD; k += 2) {
      const vt = v128.load(tRow + <usize>(k * 8));
      const vb = v128.load(coeffBuf + <usize>(k * 8));
      acc = f64x2.add(acc, f64x2.mul(vt, vb));
    }
    const sum = f64x2.extract_lane(acc, 0) + f64x2.extract_lane(acc, 1);
    store<f64>(nodeBuf + <usize>(j * 8), sum);
  }
  store<f64>(nodeBuf + <usize>(NODES * 8), 0.0);
}

// Exact analytical Picard integration of Chebyshev series g(tau) = sum gamma_k T_k(tau)
// subject to initial value y(-1) = y0, scaled by half-interval omega2 = (tf - t0) / 2.
export function integrateChebyshevPicard(
  gammaBuf: usize,
  betaBuf: usize,
  y0: f64,
  omega2: f64
): void {
  // For k = 1..DEG_N-1: beta_k = omega2 * (gamma_{k-1} - gamma_{k+1}) / (2k)
  // For k = DEG_N:      beta_N = omega2 * gamma_{N-1} / (2N)
  // (beta_1 uses gamma_0 - gamma_2; wait: standard Chebyshev integral uses 2*c_0? Wait:
  //  Actually int T_0 = T_1 => beta_1 has gamma_0 * 1 - gamma_2 / 2? Let's verify exact Chebyshev integral identity!)
  // Identity:
  //   d/dx T_0(x) = 0
  //   d/dx T_1(x) = T_0(x)
  //   d/dx T_2(x) = 4 T_1(x)
  //   d/dx (T_{k+1}(x)/(k+1) - T_{k-1}(x)/(k-1)) = 2 T_k(x) for k >= 2
  //   d/dx (T_2(x)/4 - T_0(x)/4) = T_1(x)
  // Therefore if g(x) = sum_{k=0}^N gamma_k T_k(x), then G'(x) = g(x) where G(x) = sum_{k=0}^N beta_k T_k(x) has:
  //   beta_1 = omega2 * (gamma_0 - 0.5 * gamma_2)
  //   beta_k = omega2 * (gamma_{k-1} - gamma_{k+1}) / (2 * k)  for k = 2 .. N-1
  //   beta_N = omega2 * gamma_{N-1} / (2 * N)
  // Let's double check:
  //   Take g(x) = gamma_0 + gamma_1 T_1(x) + gamma_2 T_2(x).
  //   Integral G(x) = gamma_0 x + gamma_1 x^2/2 + gamma_2 (4 x^3 / 3 - x).
  //   Wait: T_1(x) = x, T_2(x) = 2x^2 - 1 => x^2/2 = (T_2 + 1)/4, T_3(x) = 4x^3 - 3x => 4x^3/3 - x = T_3/3? Wait:
  //   d/dx (T_3/6 - T_1/2) = (12x^2 - 3)/6 - 1/2 = 2x^2 - 1 = T_2(x)!
  //   Wait: look at the T_1 coefficient in G(x):
  //   From gamma_0 T_0: +gamma_0 T_1
  //   From gamma_2 T_2: -gamma_2 / 2 * T_1!
  //   So beta_1 = gamma_0 - 0.5 * gamma_2!
  //   And for k=2: from gamma_1 T_1: +gamma_1 / 4 * T_2; from gamma_3 T_3: -gamma_3 / 4 * T_2!
  //   Because d/dx (T_4/8 - T_2/4) = (16x^3 - 8x)/8 - (4x)/4 = 2x^3 - 2x? Wait: T_4 = 8x^4 - 8x^2 + 1 => T_4' = 32x^3 - 16x => T_4'/8 = 4x^3 - 2x; T_2'/4 = x => 4x^3 - 3x = T_3(x)!
  //   So int T_3 = T_4/8 - T_2/4, meaning T_2 gets -gamma_3/4!
  //   Thus:
  //     beta_1 = omega2 * (gamma_0 - 0.5 * gamma_2)
  //     beta_k = omega2 * (gamma_{k-1} - gamma_{k+1}) / (2*k) for k = 2..N-1
  //     beta_N = omega2 * gamma_{N-1} / (2*N)
  // That's 100% exact!

  const g0 = load<f64>(gammaBuf);
  const g2 = load<f64>(gammaBuf + 16);
  const b1 = omega2 * (g0 - 0.5 * g2);
  store<f64>(betaBuf + 8, b1);

  let altSum: f64 = b1; // (-1)^(1+1) * beta_1 = +beta_1
  for (let k: i32 = 2; k < DEG_N; k++) {
    const gm = load<f64>(gammaBuf + <usize>((k - 1) * 8));
    const gp = load<f64>(gammaBuf + <usize>((k + 1) * 8));
    const bk = omega2 * (gm - gp) / (<f64>(2 * k));
    store<f64>(betaBuf + <usize>(k * 8), bk);
    const sign: f64 = ((k & 1) == 1) ? 1.0 : -1.0;
    altSum += sign * bk;
  }

  const gNm1 = load<f64>(gammaBuf + <usize>((DEG_N - 1) * 8));
  const bN = omega2 * gNm1 / (<f64>(2 * DEG_N));
  store<f64>(betaBuf + <usize>(DEG_N * 8), bN);
  // DEG_N = 32 (even), so (-1)^(32+1) = -1
  altSum -= bN;

  // Enforce y(-1) = beta_0 + sum_{k=1}^N (-1)^k beta_k = y0
  store<f64>(betaBuf, y0 + altSum);
  store<f64>(betaBuf + <usize>(NODES * 8), 0.0);
}
