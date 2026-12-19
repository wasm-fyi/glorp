import {
  DX,
  DY,
  NS,
  NX,
  NY,
  getC,
  getU,
  getV,
  setC,
} from "./grid";

@inline
function getDiffusivity(s: i32): f64 {
  if (s == 0) return 0.0022;
  if (s == 1) return 0.0016;
  if (s == 2) return 0.0011;
  return 0.0035;
}

export function stepAdvectDiffuseReact(
  src: usize,
  dst: usize,
  dt: f64,
  reactRate: f64
): void {
  const invDx: f64 = 1.0 / DX;
  const invDy: f64 = 1.0 / DY;

  for (let y: i32 = 0; y < NY; y++) {
    const ym: i32 = y > 0 ? y - 1 : 0;
    const yp: i32 = y + 1 < NY ? y + 1 : NY - 1;

    for (let x: i32 = 0; x < NX; x++) {
      const xm: i32 = x > 0 ? x - 1 : 0;
      const xp: i32 = x + 1 < NX ? x + 1 : NX - 1;

      const uW: f64 = getU(x, y);
      const uE: f64 = getU(x + 1, y);
      const vS: f64 = getV(x, y);
      const vN: f64 = getV(x, y + 1);

      for (let s: i32 = 0; s < NS; s++) {
        const dCoeff: f64 = getDiffusivity(s);
        const cC: f64 = getC(src, x, y, s);
        const cW: f64 = getC(src, xm, y, s);
        const cE: f64 = getC(src, xp, y, s);
        const cS: f64 = getC(src, x, ym, s);
        const cN: f64 = getC(src, x, yp, s);

        // Conservative upwind advective fluxes (zero flux on outer walls x=0/NX, y=0/NY)
        const fW: f64 = x == 0 ? 0.0 : (uW >= 0.0 ? uW * cW : uW * cC);
        const fE: f64 = x == NX - 1 ? 0.0 : (uE >= 0.0 ? uE * cC : uE * cE);
        const gS: f64 = y == 0 ? 0.0 : (vS >= 0.0 ? vS * cS : vS * cC);
        const gN: f64 = y == NY - 1 ? 0.0 : (vN >= 0.0 ? vN * cC : vN * cN);

        // Neumann zero-flux diffusive fluxes
        const dW: f64 = x == 0 ? 0.0 : dCoeff * (cC - cW) * invDx;
        const dE: f64 = x == NX - 1 ? 0.0 : dCoeff * (cE - cC) * invDx;
        const dS: f64 = y == 0 ? 0.0 : dCoeff * (cC - cS) * invDy;
        const dN: f64 = y == NY - 1 ? 0.0 : dCoeff * (cN - cC) * invDy;

        const advDiv: f64 = (fE - fW) * invDx + (gN - gS) * invDy;
        const diffDiv: f64 = (dE - dW) * invDx + (dN - dS) * invDy;
        let nextVal: f64 = cC + dt * (diffDiv - advDiv);
        if (nextVal < 0.0) nextVal = 0.0;
        setC(dst, x, y, s, nextVal);
      }

      // Bimolecular reaction A + B -> P preserving (A+P) and (B+P)
      if (reactRate > 0.0) {
        const a: f64 = getC(dst, x, y, 0);
        const b: f64 = getC(dst, x, y, 1);
        const p: f64 = getC(dst, x, y, 2);
        let dReact: f64 = reactRate * a * b * dt;
        if (dReact > a) dReact = a;
        if (dReact > b) dReact = b;
        setC(dst, x, y, 0, a - dReact);
        setC(dst, x, y, 1, b - dReact);
        setC(dst, x, y, 2, p + dReact);
      }
    }
  }
}
