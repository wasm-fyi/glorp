import {
  MAX_TRADERS,
  POS_ACTIVE_PTR,
  POS_SIZE_PTR,
  F32_ADL_SCORE_PTR,
  HEAP_IDX_PTR,
  HEAP_SCORE_PTR,
} from "./arena";

export class AdlMaxHeap {
  size: i32 = 0;

  clear(): void {
    this.size = 0;
  }

  push(traderIdx: i32, score: f32): void {
    let i = this.size;
    if (i >= MAX_TRADERS) return;
    this.size = i + 1;
    store<i32>(HEAP_IDX_PTR + <usize>(i << 2), traderIdx);
    store<f32>(HEAP_SCORE_PTR + <usize>(i << 2), score);

    while (i > 0) {
      const parent = (i - 1) >> 1;
      const pScore = load<f32>(HEAP_SCORE_PTR + <usize>(parent << 2));
      const cScore = load<f32>(HEAP_SCORE_PTR + <usize>(i << 2));
      if (pScore >= cScore) break;

      const pIdx = load<i32>(HEAP_IDX_PTR + <usize>(parent << 2));
      const cIdx = load<i32>(HEAP_IDX_PTR + <usize>(i << 2));
      store<i32>(HEAP_IDX_PTR + <usize>(parent << 2), cIdx);
      store<f32>(HEAP_SCORE_PTR + <usize>(parent << 2), cScore);
      store<i32>(HEAP_IDX_PTR + <usize>(i << 2), pIdx);
      store<f32>(HEAP_SCORE_PTR + <usize>(i << 2), pScore);
      i = parent;
    }
  }

  popTrader(): i32 {
    if (this.size <= 0) return -1;
    const topIdx = load<i32>(HEAP_IDX_PTR);
    this.size -= 1;
    if (this.size > 0) {
      const lastIdx = load<i32>(HEAP_IDX_PTR + <usize>(this.size << 2));
      const lastScore = load<f32>(HEAP_SCORE_PTR + <usize>(this.size << 2));
      store<i32>(HEAP_IDX_PTR, lastIdx);
      store<f32>(HEAP_SCORE_PTR, lastScore);

      let i: i32 = 0;
      while (true) {
        const l = (i << 1) + 1;
        const r = l + 1;
        let largest = i;
        if (l < this.size && load<f32>(HEAP_SCORE_PTR + <usize>(l << 2)) > load<f32>(HEAP_SCORE_PTR + <usize>(largest << 2))) {
          largest = l;
        }
        if (r < this.size && load<f32>(HEAP_SCORE_PTR + <usize>(r << 2)) > load<f32>(HEAP_SCORE_PTR + <usize>(largest << 2))) {
          largest = r;
        }
        if (largest == i) break;

        const iIdx = load<i32>(HEAP_IDX_PTR + <usize>(i << 2));
        const iSc = load<f32>(HEAP_SCORE_PTR + <usize>(i << 2));
        const mIdx = load<i32>(HEAP_IDX_PTR + <usize>(largest << 2));
        const mSc = load<f32>(HEAP_SCORE_PTR + <usize>(largest << 2));
        store<i32>(HEAP_IDX_PTR + <usize>(i << 2), mIdx);
        store<f32>(HEAP_SCORE_PTR + <usize>(i << 2), mSc);
        store<i32>(HEAP_IDX_PTR + <usize>(largest << 2), iIdx);
        store<f32>(HEAP_SCORE_PTR + <usize>(largest << 2), iSc);
        i = largest;
      }
    }
    return topIdx;
  }

  /**
   * Builds a max-heap of profitable counterparties on the opposite side of `targetSign`
   * ranked by PnL% * EffectiveLeverage.
   */
  buildForSide(targetSign: f64): void {
    this.clear();
    for (let i: i32 = 0; i < MAX_TRADERS; i++) {
      if (load<i32>(POS_ACTIVE_PTR + <usize>(i << 2)) == 0) continue;
      const sz = load<f64>(POS_SIZE_PTR + <usize>(i << 3));
      // Must be opposite side to absorb bankrupt position
      if (sz * targetSign >= 0.0) continue;
      const score = load<f32>(F32_ADL_SCORE_PTR + <usize>(i << 2));
      if (score > 0.0) {
        this.push(i, score);
      }
    }
  }
}
