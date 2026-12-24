// 4th-order Runge-Kutta (RK4) integration of a 32-member coupled Lorenz chaotic attractor ensemble.
const N_MEM = 32;
const N_STEPS = 400;

const xs = new Float64Array(N_MEM);
const ys = new Float64Array(N_MEM);
const zs = new Float64Array(N_MEM);
const maxR = new Float64Array(N_MEM);

function __workloadChecksum() {
  const sigma = 10.0;
  const rho = 28.0;
  const beta = 8.0 / 3.0;
  const dt = 0.005;
  const halfDt = 0.5 * dt;
  const sixthDt = dt / 6.0;
  const coupling = 0.05;

  // Deterministic initial conditions slightly perturbed across the ensemble
  for (let i = 0; i < N_MEM; i++) {
    xs[i] = 1.0 + i * 0.15;
    ys[i] = 1.0 - (i % 7) * 0.2;
    zs[i] = 15.0 + (i % 5) * 0.8;
    maxR[i] = 0.0;
  }

  for (let step = 0; step < N_STEPS; step++) {
    // Compute ensemble mean x for weak diffusive coupling
    let meanX = 0.0;
    for (let i = 0; i < N_MEM; i++) meanX += xs[i];
    meanX /= N_MEM;

    for (let i = 0; i < N_MEM; i++) {
      const x0 = xs[i];
      const y0 = ys[i];
      const z0 = zs[i];

      // k1
      const k1x = sigma * (y0 - x0) + coupling * (meanX - x0);
      const k1y = x0 * (rho - z0) - y0;
      const k1z = x0 * y0 - beta * z0;

      // k2
      const x1 = x0 + halfDt * k1x;
      const y1 = y0 + halfDt * k1y;
      const z1 = z0 + halfDt * k1z;
      const k2x = sigma * (y1 - x1) + coupling * (meanX - x1);
      const k2y = x1 * (rho - z1) - y1;
      const k2z = x1 * y1 - beta * z1;

      // k3
      const x2 = x0 + halfDt * k2x;
      const y2 = y0 + halfDt * k2y;
      const z2 = z0 + halfDt * k2z;
      const k3x = sigma * (y2 - x2) + coupling * (meanX - x2);
      const k3y = x2 * (rho - z2) - y2;
      const k3z = x2 * y2 - beta * z2;

      // k4
      const x3 = x0 + dt * k3x;
      const y3 = y0 + dt * k3y;
      const z3 = z0 + dt * k3z;
      const k4x = sigma * (y3 - x3) + coupling * (meanX - x3);
      const k4y = x3 * (rho - z3) - y3;
      const k4z = x3 * y3 - beta * z3;

      const nx = x0 + sixthDt * (k1x + 2.0 * k2x + 2.0 * k3x + k4x);
      const ny = y0 + sixthDt * (k1y + 2.0 * k2y + 2.0 * k3y + k4y);
      const nz = z0 + sixthDt * (k1z + 2.0 * k2z + 2.0 * k3z + k4z);

      xs[i] = nx;
      ys[i] = ny;
      zs[i] = nz;

      const r = Math.sqrt(nx * nx + ny * ny + nz * nz);
      if (r > maxR[i]) maxR[i] = r;
    }
  }

  let hash = 2166136261 >>> 0;
  for (let i = 0; i < N_MEM; i++) {
    const qx = Math.floor((xs[i] + 100.0) * 100.0) | 0;
    const qy = Math.floor((ys[i] + 100.0) * 100.0) | 0;
    const qz = Math.floor((zs[i] + 100.0) * 100.0) | 0;
    const qr = Math.floor(maxR[i] * 100.0) | 0;
    hash = Math.imul(hash ^ (qx & 0xffff), 16777619) >>> 0;
    hash = Math.imul(hash ^ (qy & 0xffff), 16777619) >>> 0;
    hash = Math.imul(hash ^ (qz & 0xffff), 16777619) >>> 0;
    hash = Math.imul(hash ^ (qr & 0xffff), 16777619) >>> 0;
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
