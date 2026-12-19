import { computeChristoffel, computeChristoffelAndDerivs } from "./christoffel";
import { getF64, setF64 } from "./mem";
import { metricNormSq } from "./metric";

// Max state size for dim=3:
// x(3) + v(3) + J(9) + W(9) = 24 doubles
export const MAX_STATE: i32 = 24;

const k1: usize = memory.data(MAX_STATE * 8);
const k2: usize = memory.data(MAX_STATE * 8);
const k3: usize = memory.data(MAX_STATE * 8);
const k4: usize = memory.data(MAX_STATE * 8);
const tmpState: usize = memory.data(MAX_STATE * 8);
const gammaBuf: usize = memory.data(27 * 8);
const dGammaBuf: usize = memory.data(3 * 27 * 8);
const tmpG: usize = memory.data(9 * 8);

function evalGeodesicJacobiRHS(
  manifold: i32,
  dim: i32,
  state: usize,
  deriv: usize
): void {
  const xOff: i32 = 0;
  const vOff: i32 = dim;
  const jOff: i32 = 2 * dim;
  const wOff: i32 = 2 * dim + dim * dim;

  // x is at state[0..dim-1]
  computeChristoffelAndDerivs(manifold, dim, state, gammaBuf, dGammaBuf);

  // dx/dt = v
  for (let k: i32 = 0; k < dim; k++) {
    setF64(deriv, xOff + k, getF64(state, vOff + k));
  }

  // dv^k/dt = -Gamma^k_{ij} v^i v^j
  for (let k: i32 = 0; k < dim; k++) {
    let acc: f64 = 0.0;
    for (let i: i32 = 0; i < dim; i++) {
      const vi: f64 = getF64(state, vOff + i);
      for (let j: i32 = 0; j < dim; j++) {
        const g: f64 = getF64(gammaBuf, (k * dim + i) * dim + j);
        acc -= g * vi * getF64(state, vOff + j);
      }
    }
    setF64(deriv, vOff + k, acc);
  }

  // Variational Jacobi field ODE:
  // dJ^k_b/dt = W^k_b
  // dW^k_b/dt = -(d_m Gamma^k_{ij}) J^m_b v^i v^j - 2 Gamma^k_{ij} v^i W^j_b
  for (let k: i32 = 0; k < dim; k++) {
    for (let b: i32 = 0; b < dim; b++) {
      const kb: i32 = k * dim + b;
      setF64(deriv, jOff + kb, getF64(state, wOff + kb));

      let wDot: f64 = 0.0;
      for (let i: i32 = 0; i < dim; i++) {
        const vi: f64 = getF64(state, vOff + i);
        for (let j: i32 = 0; j < dim; j++) {
          const vj: f64 = getF64(state, vOff + j);
          const g: f64 = getF64(gammaBuf, (k * dim + i) * dim + j);
          const wjb: f64 = getF64(state, wOff + j * dim + b);
          wDot -= 2.0 * g * vi * wjb;

          for (let m: i32 = 0; m < dim; m++) {
            const dg: f64 = getF64(dGammaBuf, m * 27 + (k * dim + i) * dim + j);
            const jmb: f64 = getF64(state, jOff + m * dim + b);
            wDot -= dg * jmb * vi * vj;
          }
        }
      }
      setF64(deriv, wOff + kb, wDot);
    }
  }
}

export let lastArcLength: f64 = 0.0;
export let lastSpeedDrift: f64 = 0.0;

// Integrate geodesic + Jacobi field from t=0 to t=1 using RK4
export function integrateExpMap(
  manifold: i32,
  dim: i32,
  pBuf: usize,
  v0Buf: usize,
  nSteps: i32,
  outState: usize
): void {
  const nState: i32 = 2 * dim + 2 * dim * dim;
  const vOff: i32 = dim;
  const jOff: i32 = 2 * dim;
  const wOff: i32 = 2 * dim + dim * dim;

  for (let i: i32 = 0; i < dim; i++) {
    setF64(outState, i, getF64(pBuf, i));
    setF64(outState, vOff + i, getF64(v0Buf, i));
  }
  for (let i: i32 = 0; i < dim * dim; i++) {
    setF64(outState, jOff + i, 0.0);
    setF64(outState, wOff + i, 0.0);
  }
  for (let i: i32 = 0; i < dim; i++) {
    setF64(outState, wOff + i * dim + i, 1.0);
  }

  const speed0: f64 = Math.sqrt(metricNormSq(manifold, dim, outState, outState + <usize>(vOff << 3), tmpG));
  const dt: f64 = 1.0 / <f64>nSteps;
  const halfDt: f64 = 0.5 * dt;
  const dt6: f64 = dt / 6.0;

  let arcLen: f64 = 0.0;
  let prevSpeed: f64 = speed0;

  for (let step: i32 = 0; step < nSteps; step++) {
    evalGeodesicJacobiRHS(manifold, dim, outState, k1);

    for (let i: i32 = 0; i < nState; i++) {
      setF64(tmpState, i, getF64(outState, i) + halfDt * getF64(k1, i));
    }
    evalGeodesicJacobiRHS(manifold, dim, tmpState, k2);

    for (let i: i32 = 0; i < nState; i++) {
      setF64(tmpState, i, getF64(outState, i) + halfDt * getF64(k2, i));
    }
    evalGeodesicJacobiRHS(manifold, dim, tmpState, k3);

    for (let i: i32 = 0; i < nState; i++) {
      setF64(tmpState, i, getF64(outState, i) + dt * getF64(k3, i));
    }
    evalGeodesicJacobiRHS(manifold, dim, tmpState, k4);

    for (let i: i32 = 0; i < nState; i++) {
      const inc: f64 = dt6 * (
        getF64(k1, i) +
        2.0 * getF64(k2, i) +
        2.0 * getF64(k3, i) +
        getF64(k4, i)
      );
      setF64(outState, i, getF64(outState, i) + inc);
    }

    const curSpeed: f64 = Math.sqrt(metricNormSq(manifold, dim, outState, outState + <usize>(vOff << 3), tmpG));
    arcLen += 0.5 * (prevSpeed + curSpeed) * dt;
    prevSpeed = curSpeed;
  }

  lastArcLength = arcLen;
  lastSpeedDrift = Math.abs(prevSpeed - speed0);
}

// Parallel transport a tangent vector u0 along a geodesic starting at (p, v0)
const ptState: usize = memory.data(9 * 8); // x(3), v(3), u(3)
const ptK1: usize = memory.data(9 * 8);
const ptK2: usize = memory.data(9 * 8);
const ptK3: usize = memory.data(9 * 8);
const ptK4: usize = memory.data(9 * 8);
const ptTmp: usize = memory.data(9 * 8);

function evalParallelTransportRHS(manifold: i32, dim: i32, s: usize, d: usize): void {
  const vOff: i32 = dim;
  const uOff: i32 = 2 * dim;
  computeChristoffel(manifold, dim, s, gammaBuf);

  for (let k: i32 = 0; k < dim; k++) {
    setF64(d, k, getF64(s, vOff + k));
    let dv: f64 = 0.0;
    let du: f64 = 0.0;
    for (let i: i32 = 0; i < dim; i++) {
      const vi: f64 = getF64(s, vOff + i);
      for (let j: i32 = 0; j < dim; j++) {
        const g: f64 = getF64(gammaBuf, (k * dim + i) * dim + j);
        dv -= g * vi * getF64(s, vOff + j);
        du -= g * vi * getF64(s, uOff + j);
      }
    }
    setF64(d, vOff + k, dv);
    setF64(d, uOff + k, du);
  }
}

export function parallelTransport(
  manifold: i32,
  dim: i32,
  pBuf: usize,
  v0Buf: usize,
  u0Buf: usize,
  nSteps: i32,
  outU1: usize
): f64 {
  const nS: i32 = 3 * dim;
  const vOff: i32 = dim;
  const uOff: i32 = 2 * dim;

  for (let i: i32 = 0; i < dim; i++) {
    setF64(ptState, i, getF64(pBuf, i));
    setF64(ptState, vOff + i, getF64(v0Buf, i));
    setF64(ptState, uOff + i, getF64(u0Buf, i));
  }

  const uNorm0: f64 = Math.sqrt(metricNormSq(manifold, dim, ptState, ptState + <usize>(uOff << 3), tmpG));
  const dt: f64 = 1.0 / <f64>nSteps;
  const halfDt: f64 = 0.5 * dt;
  const dt6: f64 = dt / 6.0;

  for (let step: i32 = 0; step < nSteps; step++) {
    evalParallelTransportRHS(manifold, dim, ptState, ptK1);
    for (let i: i32 = 0; i < nS; i++) setF64(ptTmp, i, getF64(ptState, i) + halfDt * getF64(ptK1, i));
    evalParallelTransportRHS(manifold, dim, ptTmp, ptK2);
    for (let i: i32 = 0; i < nS; i++) setF64(ptTmp, i, getF64(ptState, i) + halfDt * getF64(ptK2, i));
    evalParallelTransportRHS(manifold, dim, ptTmp, ptK3);
    for (let i: i32 = 0; i < nS; i++) setF64(ptTmp, i, getF64(ptState, i) + dt * getF64(ptK3, i));
    evalParallelTransportRHS(manifold, dim, ptTmp, ptK4);
    for (let i: i32 = 0; i < nS; i++) {
      const inc: f64 = dt6 * (getF64(ptK1, i) + 2.0 * getF64(ptK2, i) + 2.0 * getF64(ptK3, i) + getF64(ptK4, i));
      setF64(ptState, i, getF64(ptState, i) + inc);
    }
  }

  for (let i: i32 = 0; i < dim; i++) {
    setF64(outU1, i, getF64(ptState, uOff + i));
  }
  const uNorm1: f64 = Math.sqrt(metricNormSq(manifold, dim, ptState, ptState + <usize>(uOff << 3), tmpG));
  return Math.abs(uNorm1 - uNorm0);
}
