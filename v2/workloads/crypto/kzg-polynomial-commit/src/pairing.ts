// BN254 Optimal Ate multi-pairing: e(P1, Q1) * e(P2, Q2) == 1
import { feCopy, feIsZero } from "./field";
import {
  FQ2_BYTES, FQ12_BYTES,
  fq2Zero, fq2Copy, fq2Add, fq2Sub, fq2Neg, fq2Double, fq2Mul, fq2Sqr, fq2Inv, fq2MulScalar,
  fq12Zero, fq12Copy, fq12One, fq12IsOne, fq12Conj, fq12Mul, fq12Sqr, fq12Inv,
  fq12Frob1, fq12Frob2, fq12Frob3, fq12PowX, g2Frob1Coords, g2Frob2Coords
} from "./tower";
import { G2_AFF_BYTES, g2AffCopy, g2AffIsInf } from "./curve";

// 6*x + 2 = 29793968203157093288 = 0x19d797039be763ba8 (65 bits: bit 64 down to 0)
const ATE_HI: u64 = 1; // bit 64 is 1
const ATE_LO: u64 = 0x9d797039be763ba8;

// Scratch memory for pairing & final exponentiation (4608 bytes)
const P_SCRATCH: usize = memory.data(4608);

function lineDbl(tAff: usize, pAff: usize, lineOut: usize): void {
  const lam = P_SCRATCH;
  const num = P_SCRATCH + 64;
  const den = P_SCRATCH + 128;
  const rx = P_SCRATCH + 192;
  const ry = P_SCRATCH + 256;

  // lam = 3*xT^2 / (2*yT)
  fq2Sqr(num, tAff);
  fq2Double(den, num);
  fq2Add(num, den, num);
  fq2Double(den, tAff + 64);
  fq2Inv(den, den);
  fq2Mul(lam, num, den);

  // xR = lam^2 - 2*xT
  fq2Sqr(rx, lam);
  fq2Double(den, tAff);
  fq2Sub(rx, rx, den);

  // yR = lam*(xT - xR) - yT
  fq2Sub(ry, tAff, rx);
  fq2Mul(ry, lam, ry);
  fq2Sub(ry, ry, tAff + 64);

  // line = ((py, 0, 0), (-lam*px, lam*xT - yT, 0))
  fq12Zero(lineOut);
  feCopy(lineOut, pAff + 32); // c0.0 = (py, 0)
  fq2MulScalar(lineOut + 192, lam, pAff);
  fq2Neg(lineOut + 192, lineOut + 192);
  fq2Mul(lineOut + 256, lam, tAff);
  fq2Sub(lineOut + 256, lineOut + 256, tAff + 64);

  fq2Copy(tAff, rx);
  fq2Copy(tAff + 64, ry);
}

function lineAdd(tAff: usize, qAff: usize, pAff: usize, lineOut: usize): void {
  const lam = P_SCRATCH;
  const num = P_SCRATCH + 64;
  const den = P_SCRATCH + 128;
  const rx = P_SCRATCH + 192;
  const ry = P_SCRATCH + 256;

  fq2Sub(num, qAff + 64, tAff + 64);
  fq2Sub(den, qAff, tAff);
  fq2Inv(den, den);
  fq2Mul(lam, num, den);

  fq2Sqr(rx, lam);
  fq2Sub(rx, rx, tAff);
  fq2Sub(rx, rx, qAff);

  fq2Sub(ry, tAff, rx);
  fq2Mul(ry, lam, ry);
  fq2Sub(ry, ry, tAff + 64);

  fq12Zero(lineOut);
  feCopy(lineOut, pAff + 32);
  fq2MulScalar(lineOut + 192, lam, pAff);
  fq2Neg(lineOut + 192, lineOut + 192);
  fq2Mul(lineOut + 256, lam, tAff);
  fq2Sub(lineOut + 256, lineOut + 256, tAff + 64);

  fq2Copy(tAff, rx);
  fq2Copy(tAff + 64, ry);
}

function fq12Pow6(d: usize, a: usize): void {
  const t2 = P_SCRATCH + 320;
  const t4 = P_SCRATCH + 704;
  fq12Sqr(t2, a);
  fq12Sqr(t4, t2);
  fq12Mul(d, t2, t4);
}

function finalExp(f: usize, out: usize): void {
  // Easy part: f1 = conj(f) * inv(f); f2 = frob2(f1) * f1
  const f1 = P_SCRATCH + 1088;
  const f2 = P_SCRATCH + 1472;
  const tmp = P_SCRATCH + 1856;

  fq12Conj(f1, f);
  fq12Inv(tmp, f);
  fq12Mul(f1, f1, tmp);
  fq12Frob2(f2, f1);
  fq12Mul(f2, f2, f1);

  // Hard part (Fuentes-Castaneda for BN254):
  const fx = P_SCRATCH + 2240;
  const fx2 = P_SCRATCH + 2624;
  const fx3 = P_SCRATCH + 3008;
  const accA = P_SCRATCH + 3392;
  const accB = P_SCRATCH + 3776;

  fq12PowX(fx, f2);
  fq12PowX(fx2, fx);
  fq12PowX(fx3, fx2);

  // f6x, f12x, f18x
  fq12Pow6(tmp, fx);          // f6x
  fq12Sqr(accA, tmp);         // f12x
  fq12Mul(accB, tmp, accA);   // f18x

  // f6x2, f12x2, f18x2, f30x2
  const f6x2 = f1;            // reuse f1 slot
  fq12Pow6(f6x2, fx2);        // f6x2
  fq12Sqr(fx, f6x2);          // reuse fx as f12x2
  fq12Mul(fx2, f6x2, fx);     // reuse fx2 as f18x2
  fq12Mul(tmp, fx2, fx);      // tmp = f30x2

  // f36x3 = pow6(pow6(fx3))
  fq12Pow6(fx, fx3);
  fq12Pow6(fx, fx);           // fx = f36x3

  // a = f36x3 * f18x2 * f12x * conj(f2)
  fq12Mul(accA, accA, fx);    // f12x * f36x3
  fq12Mul(accA, accA, fx2);   // * f18x2
  fq12Conj(fx3, f2);          // conj(f2)
  fq12Mul(accA, accA, fx3);   // a

  // b = f36x3 * f30x2 * f18x * sqr(f2)
  fq12Mul(accB, accB, fx);    // f18x * f36x3
  fq12Mul(accB, accB, tmp);   // * f30x2
  fq12Sqr(fx3, f2);
  fq12Mul(accB, accB, fx3);   // b

  // c = f6x2 * f2
  fq12Mul(fx, f6x2, f2);      // c

  // res = frob3(f2) * frob2(c) * conj(frob1(a)) * conj(b)
  fq12Frob3(out, f2);
  fq12Frob2(tmp, fx);
  fq12Mul(out, out, tmp);
  fq12Frob1(tmp, accA);
  fq12Conj(tmp, tmp);
  fq12Mul(out, out, tmp);
  fq12Conj(tmp, accB);
  fq12Mul(out, out, tmp);
}

// Compute e(P1, Q1) * e(P2, Q2) == 1
export function pairingCheck2(p1Aff: usize, q1Aff: usize, p2Aff: usize, q2Aff: usize): bool {
  const act1 = !g2AffIsInf(q1Aff) && !(feIsZero(p1Aff) && feIsZero(p1Aff + 32));
  const act2 = !g2AffIsInf(q2Aff) && !(feIsZero(p2Aff) && feIsZero(p2Aff + 32));
  if (!act1 && !act2) return true;

  const t1 = memory.data(128);
  const t2 = memory.data(128);
  const q1f1 = memory.data(128);
  const q1f2 = memory.data(128);
  const q2f1 = memory.data(128);
  const q2f2 = memory.data(128);
  const f = memory.data(384);
  const line = memory.data(384);
  const res = memory.data(384);

  if (act1) g2AffCopy(t1, q1Aff);
  if (act2) g2AffCopy(t2, q2Aff);
  fq12One(f);

  // Bits 63 down to 0 of (6x + 2) = 0x1_9d797039be763ba8
  for (let bit: i32 = 63; bit >= 0; bit--) {
    fq12Sqr(f, f);
    if (act1) {
      lineDbl(t1, p1Aff, line);
      fq12Mul(f, f, line);
    }
    if (act2) {
      lineDbl(t2, p2Aff, line);
      fq12Mul(f, f, line);
    }
    if (((ATE_LO >> <u64>bit) & 1) != 0) {
      if (act1) {
        lineAdd(t1, q1Aff, p1Aff, line);
        fq12Mul(f, f, line);
      }
      if (act2) {
        lineAdd(t2, q2Aff, p2Aff, line);
        fq12Mul(f, f, line);
      }
    }
  }

  // Frobenius corrections
  if (act1) {
    g2Frob1Coords(q1f1, q1f1 + 64, q1Aff, q1Aff + 64);
    lineAdd(t1, q1f1, p1Aff, line);
    fq12Mul(f, f, line);

    g2Frob2Coords(q1f2, q1f2 + 64, q1Aff, q1Aff + 64);
    fq2Neg(q1f2 + 64, q1f2 + 64);
    lineAdd(t1, q1f2, p1Aff, line);
    fq12Mul(f, f, line);
  }
  if (act2) {
    g2Frob1Coords(q2f1, q2f1 + 64, q2Aff, q2Aff + 64);
    lineAdd(t2, q2f1, p2Aff, line);
    fq12Mul(f, f, line);

    g2Frob2Coords(q2f2, q2f2 + 64, q2Aff, q2Aff + 64);
    fq2Neg(q2f2 + 64, q2f2 + 64);
    lineAdd(t2, q2f2, p2Aff, line);
    fq12Mul(f, f, line);
  }

  finalExp(f, res);
  return fq12IsOne(res);
}
