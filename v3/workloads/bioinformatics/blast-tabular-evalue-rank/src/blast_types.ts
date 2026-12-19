// External Wasm 3.0 extended-const + multivalue + nontrapping-f2i helpers
@external("ka", "ka_eval_hsp")
export declare function kaEvalHsp(bits: f64, qcov: f64, pident: f64): f64;

@external("ka", "ka_evalue_log10_q")
export declare function kaEvalueLog10Q(bits: f64): i32;

export const MAX_PROTS: i32 = 48;
export const MAX_HSPS: i32 = 768;
export const MAX_PAIRS: i32 = 384;

export class BlastStore {
  protLenA: StaticArray<i32> = new StaticArray<i32>(MAX_PROTS);
  protLenB: StaticArray<i32> = new StaticArray<i32>(MAX_PROTS);

  // Raw outfmt-6 HSP table (dir=0: A->B, dir=1: B->A)
  hspDir: StaticArray<i32> = new StaticArray<i32>(MAX_HSPS);
  hspQ: StaticArray<i32> = new StaticArray<i32>(MAX_HSPS);
  hspS: StaticArray<i32> = new StaticArray<i32>(MAX_HSPS);
  hspQStart: StaticArray<i32> = new StaticArray<i32>(MAX_HSPS);
  hspQEnd: StaticArray<i32> = new StaticArray<i32>(MAX_HSPS);
  hspSStart: StaticArray<i32> = new StaticArray<i32>(MAX_HSPS);
  hspSEnd: StaticArray<i32> = new StaticArray<i32>(MAX_HSPS);
  hspPident: StaticArray<f64> = new StaticArray<f64>(MAX_HSPS);
  hspBits: StaticArray<f64> = new StaticArray<f64>(MAX_HSPS);
  hspCount: i32 = 0;

  // Aggregated per-(dir, q, s) pair records
  pairDir: StaticArray<i32> = new StaticArray<i32>(MAX_PAIRS);
  pairQ: StaticArray<i32> = new StaticArray<i32>(MAX_PAIRS);
  pairS: StaticArray<i32> = new StaticArray<i32>(MAX_PAIRS);
  pairBits: StaticArray<f64> = new StaticArray<f64>(MAX_PAIRS);
  pairAdjScore: StaticArray<f64> = new StaticArray<f64>(MAX_PAIRS);
  pairQcov: StaticArray<f64> = new StaticArray<f64>(MAX_PAIRS);
  pairPident: StaticArray<f64> = new StaticArray<f64>(MAX_PAIRS);
  pairElog10Q: StaticArray<i32> = new StaticArray<i32>(MAX_PAIRS);
  pairCount: i32 = 0;

  // Best hit per query in each direction
  bestAB: StaticArray<i32> = new StaticArray<i32>(MAX_PROTS);
  bestABBits: StaticArray<f64> = new StaticArray<f64>(MAX_PROTS);
  bestABElog10: StaticArray<i32> = new StaticArray<i32>(MAX_PROTS);
  bestBA: StaticArray<i32> = new StaticArray<i32>(MAX_PROTS);
  bestBABits: StaticArray<f64> = new StaticArray<f64>(MAX_PROTS);
  bestBAElog10: StaticArray<i32> = new StaticArray<i32>(MAX_PROTS);

  // Scratch indices for sorting HSPs inside one (dir, q, s) group
  grpIdx: StaticArray<i32> = new StaticArray<i32>(32);

  reset(): void {
    this.hspCount = 0;
    this.pairCount = 0;
    for (let i = 0; i < MAX_PROTS; i++) {
      this.bestAB[i] = -1;
      this.bestABBits[i] = -1.0;
      this.bestABElog10[i] = 999999;
      this.bestBA[i] = -1;
      this.bestBABits[i] = -1.0;
      this.bestBAElog10[i] = 999999;
    }
  }

  pushHsp(
    dir: i32,
    q: i32,
    s: i32,
    qs: i32,
    qe: i32,
    ss: i32,
    se: i32,
    pident: f64,
    bits: f64
  ): void {
    const idx = this.hspCount;
    if (idx >= MAX_HSPS) return;
    this.hspDir[idx] = dir;
    this.hspQ[idx] = q;
    this.hspS[idx] = s;
    this.hspQStart[idx] = qs;
    this.hspQEnd[idx] = qe;
    this.hspSStart[idx] = ss;
    this.hspSEnd[idx] = se;
    this.hspPident[idx] = pident;
    this.hspBits[idx] = bits;
    this.hspCount = idx + 1;
  }
}

export function mix64(h: u64, v: u64): u64 {
  return (h ^ v) * 1099511628211;
}

class Rng {
  state: u64;
  constructor(seed: u64) {
    this.state = seed;
  }
  next(): u64 {
    let x = this.state;
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    this.state = x;
    return x;
  }
  nextInt(bound: i32): i32 {
    return i32(this.next() % u64(bound));
  }
}

export function synthesizeOutfmt6Stream(store: BlastStore): void {
  const rng = new Rng(0xB1A576E3E5A1B902);
  for (let i = 0; i < MAX_PROTS; i++) {
    store.protLenA[i] = 210 + ((i * 37 + rng.nextInt(90)) % 560);
    store.protLenB[i] = 205 + ((i * 41 + rng.nextInt(95)) % 560);
  }

  // Plant 36 true ortholog pairs (some with split collinear HSPs, some swapped orientation)
  for (let i = 0; i < MAX_PROTS; i++) {
    const partner = (i * 7 + 3) % MAX_PROTS;
    const lenA = store.protLenA[i];
    const lenB = store.protLenB[partner];
    const span = lenA < lenB ? lenA : lenB;

    if (i < 38) {
      const pidBase = 52.0 + f64(rng.nextInt(38));
      const split = (i & 1) == 0;
      if (split && span > 220) {
        const mid = span >> 1;
        const ovl = 12 + rng.nextInt(18);
        // Two overlapping collinear HSPs in A->B
        store.pushHsp(0, i, partner, 10, mid + ovl, 14, mid + ovl + 4, pidBase + 1.5, f64(mid) * 1.15);
        store.pushHsp(0, i, partner, mid - 4, span - 10, mid, span - 6, pidBase - 1.2, f64(span - mid) * 1.12);
        // Reciprocal B->A
        store.pushHsp(1, partner, i, 14, span - 8, 10, span - 12, pidBase, f64(span - 20) * 1.16);
      } else {
        store.pushHsp(0, i, partner, 8, span - 12, 10, span - 10, pidBase, f64(span - 20) * 1.18);
        store.pushHsp(1, partner, i, 10, span - 10, 8, span - 12, pidBase + 0.4, f64(span - 20) * 1.19);
      }
    }

    // Add competing paralogs and low-coverage domain-only hits
    for (let k = 1; k <= 3; k++) {
      const altB = (partner + k * 5) % MAX_PROTS;
      const altSpan = (span * (3 + k)) / 10;
      const bits = f64(altSpan) * (0.85 + 0.08 * f64(k));
      const pid = 34.0 + f64(rng.nextInt(30));
      // Make some hits reverse-strand / non-collinear or low-coverage
      if (k == 1) {
        // Short high-identity domain hit that fails 50% qcov threshold
        store.pushHsp(0, i, altB, 20, 20 + lenA / 3, 15, 15 + lenA / 3, 88.0, 245.0);
        store.pushHsp(1, altB, i, 15, 15 + lenA / 3, 20, 20 + lenA / 3, 87.5, 242.0);
      } else if (k == 2) {
        // Non-collinear split (inverted subject) that shouldn't merge into one collinear block
        store.pushHsp(0, i, altB, 10, 10 + altSpan / 2, 120, 120 + altSpan / 2, pid, bits * 0.55);
        store.pushHsp(0, i, altB, 15 + altSpan / 2, 15 + altSpan, 15, 15 + altSpan / 2, pid - 2.0, bits * 0.48);
      } else {
        store.pushHsp(0, i, altB, 12, 12 + altSpan, 18, 18 + altSpan, pid, bits);
        store.pushHsp(1, altB, i, 18, 18 + altSpan, 12, 12 + altSpan, pid - 0.5, bits * 0.96);
      }
    }
  }
}
