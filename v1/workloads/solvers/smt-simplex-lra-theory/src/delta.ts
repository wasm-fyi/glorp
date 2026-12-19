// Infinitesimal delta-rationals (c + k * delta) for strict inequalities in
// Dutertre-de Moura Dual Simplex (CAV 2006).
// Layout in linear memory (8 bytes: two Rational pointers):
//   +0: usize c (real rational part)
//   +4: usize k (infinitesimal delta coefficient)

import { arenaAllocBytes } from "./arena";
import {
  Q_HALF,
  Q_NEG_ONE,
  Q_ONE,
  Q_ZERO,
  ratAdd,
  ratCmp,
  ratDiv,
  ratMul,
  ratSub
} from "./rational";

export let D_ZERO: usize = 0;

export function deltaInit(): void {
  D_ZERO = deltaMake(Q_ZERO, Q_ZERO);
}

@inline
export function deltaMake(c: usize, k: usize): usize {
  const p = arenaAllocBytes(8);
  store<usize>(p, c);
  store<usize>(p + 4, k);
  return p;
}

@inline
export function deltaReal(d: usize): usize {
  return load<usize>(d);
}

@inline
export function deltaEps(d: usize): usize {
  return load<usize>(d + 4);
}

// Strict upper bound: x < b  ==>  x <= b - 1*delta
@inline
export function deltaUpperBound(b: usize, strict: bool): usize {
  return deltaMake(b, strict ? Q_NEG_ONE : Q_ZERO);
}

// Strict lower bound: x > a  ==>  x >= a + 1*delta
@inline
export function deltaLowerBound(a: usize, strict: bool): usize {
  return deltaMake(a, strict ? Q_ONE : Q_ZERO);
}

export function deltaCmp(a: usize, b: usize): i32 {
  if (a == b) return 0;
  const rc = ratCmp(deltaReal(a), deltaReal(b));
  if (rc != 0) return rc;
  return ratCmp(deltaEps(a), deltaEps(b));
}

export function deltaAdd(a: usize, b: usize): usize {
  return deltaMake(
    ratAdd(deltaReal(a), deltaReal(b)),
    ratAdd(deltaEps(a), deltaEps(b))
  );
}

export function deltaSub(a: usize, b: usize): usize {
  return deltaMake(
    ratSub(deltaReal(a), deltaReal(b)),
    ratSub(deltaEps(a), deltaEps(b))
  );
}

export function deltaMulRat(d: usize, r: usize): usize {
  return deltaMake(
    ratMul(deltaReal(d), r),
    ratMul(deltaEps(d), r)
  );
}

export function deltaDivRat(d: usize, r: usize): usize {
  return deltaMake(
    ratDiv(deltaReal(d), r),
    ratDiv(deltaEps(d), r)
  );
}

// Compute a + coeff * b
export function deltaAddMul(a: usize, coeff: usize, b: usize): usize {
  return deltaMake(
    ratAdd(deltaReal(a), ratMul(coeff, deltaReal(b))),
    ratAdd(deltaEps(a), ratMul(coeff, deltaEps(b)))
  );
}

// Concrete rational evaluation at delta = delta0: c + k * delta0
export function deltaEval(d: usize, delta0: usize): usize {
  return ratAdd(deltaReal(d), ratMul(deltaEps(d), delta0));
}

// Tighten concrete delta0 > 0 for a single variable's delta-assignment vs its active bounds.
// Ensures: if l_c < c and k < l_k => delta0 <= (c - l_c) / (l_k - k)
//          if c < u_c and k > u_k => delta0 <= (u_c - c) / (k - u_k)
export function deltaTightenConcrete(
  curDelta0: usize,
  val: usize,
  hasLower: bool,
  lower: usize,
  hasUpper: bool,
  upper: usize
): usize {
  const c = deltaReal(val);
  const k = deltaEps(val);
  let best = curDelta0;

  if (hasLower) {
    const lc = deltaReal(lower);
    const lk = deltaEps(lower);
    if (ratCmp(lc, c) < 0 && ratCmp(k, lk) < 0) {
      const ratio = ratDiv(ratSub(c, lc), ratSub(lk, k));
      if (ratCmp(ratio, best) < 0) best = ratio;
    }
  }
  if (hasUpper) {
    const uc = deltaReal(upper);
    const uk = deltaEps(upper);
    if (ratCmp(c, uc) < 0 && ratCmp(k, uk) > 0) {
      const ratio = ratDiv(ratSub(uc, c), ratSub(k, uk));
      if (ratCmp(ratio, best) < 0) best = ratio;
    }
  }
  return best;
}

export function deltaScaleHalf(d0: usize): usize {
  return ratMul(d0, Q_HALF);
}
