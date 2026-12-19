import { BIT_PTR, MAX_REACTIONS, PROP_PTR } from "./arena";

// @ts-ignore: external Wasm 3.0 tail-call + multi-value Fenwick selector
@external("ssa_tail", "fenwick_select_tail")
declare function fenwickSelectTail(
  bitPtr: usize,
  n: i32,
  topMask: i32,
  target: f64
): i32;

export function fenwickBuild(n: i32): f64 {
  memory.fill(BIT_PTR, 0, <usize>((n + 1) << 3));
  let total: f64 = 0.0;
  for (let i: i32 = 0; i < n; i++) {
    const p = load<f64>(PROP_PTR + <usize>(i << 3));
    total += p;
    let idx = i + 1;
    while (idx <= n) {
      const off = BIT_PTR + <usize>(idx << 3);
      store<f64>(off, load<f64>(off) + p);
      idx += idx & -idx;
    }
  }
  return total;
}

export function fenwickUpdate(n: i32, rxn: i32, newProp: f64): f64 {
  const pOff = PROP_PTR + <usize>(rxn << 3);
  const oldProp = load<f64>(pOff);
  const delta = newProp - oldProp;
  store<f64>(pOff, newProp);

  let idx = rxn + 1;
  while (idx <= n) {
    const bOff = BIT_PTR + <usize>(idx << 3);
    store<f64>(bOff, load<f64>(bOff) + delta);
    idx += idx & -idx;
  }
  return delta;
}

export function fenwickSelect(n: i32, rTarget: f64): i32 {
  let mask: i32 = 1;
  while ((mask << 1) <= n) {
    mask <<= 1;
  }
  return fenwickSelectTail(BIT_PTR, n, mask, rTarget);
}

/**
 * Recomputes total propensity with Wasm 3.0 relaxed-SIMD (f64x2.relaxed_madd +
 * i64x2.relaxed_laneselect) to prevent floating-point drift in the Fenwick tree.
 */
export function simdTotalPropensity(n: i32): f64 {
  let acc = f64x2.splat(0.0);
  const ones = f64x2.splat(1.0);
  const zeros = f64x2.splat(0.0);
  const mask = i64x2.splat(-1);

  let i: i32 = 0;
  while (i + 2 <= n && i + 2 <= MAX_REACTIONS) {
    const v = v128.load(PROP_PTR + <usize>(i << 3));
    const sel = i64x2.relaxed_laneselect(v, zeros, mask);
    acc = f64x2.relaxed_madd(sel, ones, acc);
    i += 2;
  }
  let total = f64x2.extract_lane(acc, 0) + f64x2.extract_lane(acc, 1);
  while (i < n) {
    total += load<f64>(PROP_PTR + <usize>(i << 3));
    i++;
  }
  return total;
}
