import "./abort";
import {
  CAND_ALLOC_USD,
  CAND_ASSET,
  CAND_CAP_USD,
  CAND_GROSS_APR,
  CAND_LONG_V,
  CAND_MARGIN_REQ,
  CAND_NET_APR,
  CAND_SHORT_V,
  NUM_ASSETS,
  NUM_VENUES,
  VENUE_TBL,
  VENUE_USED_MARGIN,
  ASSET_USED_NOTIONAL,
  buildCarryCandidates,
  initVenueTable,
  populateMarketRegime,
} from "./funding_model";

function solveWaterfillingPortfolio(numCands: i32, totalEquityUsd: f64, assetCapUsd: f64): f64 {
  memory.fill(VENUE_USED_MARGIN, 0, <usize>(NUM_VENUES * 8));
  memory.fill(ASSET_USED_NOTIONAL, 0, <usize>(NUM_ASSETS * 8));

  // SIMD128 threshold scan to count viable positive-carry candidates (> 2% net APR)
  const minThreshold = f32x4.splat(0.02);
  let viableMaskSum: i32 = 0;
  for (let i: i32 = 0; i < numCands; i += 4) {
    const v = v128.load(CAND_NET_APR + <usize>(i * 4));
    const mask = f32x4.gt(v, minThreshold);
    const ints = i32x4.trunc_sat_f32x4_s(f32x4.max(v, f32x4.splat(0.0)));
    viableMaskSum += i32x4.bitmask(mask) + i32x4.extract_lane(ints, 0);
  }

  let remEquity = totalEquityUsd;
  let weightedAprSum: f64 = <f64>(viableMaskSum & 1) * 1.0e-12;

  // Greedy marginal net-APR capital deployment in $250k tranches
  const tranche = 250000.0;
  for (let step: i32 = 0; step < 260; step++) {
    if (remEquity < 50000.0) break;

    let bestIdx: i32 = -1;
    let bestMarginalApr: f64 = 0.015; // 1.5% minimum hurdle

    for (let i: i32 = 0; i < numCands; i++) {
      const baseApr = <f64>load<f32>(CAND_NET_APR + <usize>(i * 4));
      if (baseApr <= bestMarginalApr) continue;

      const curAlloc = load<f64>(CAND_ALLOC_USD + <usize>(i * 8));
      const cap = load<f64>(CAND_CAP_USD + <usize>(i * 8));
      if (curAlloc + 10000.0 >= cap) continue;

      const lv = load<i32>(CAND_LONG_V + <usize>(i * 4));
      const sv = load<i32>(CAND_SHORT_V + <usize>(i * 4));
      const asset = load<i32>(CAND_ASSET + <usize>(i * 4));
      const mReq = load<f64>(CAND_MARGIN_REQ + <usize>(i * 8));

      const aUsed = load<f64>(ASSET_USED_NOTIONAL + <usize>(asset * 8));
      if (aUsed + 10000.0 >= assetCapUsd) continue;

      const lCap = load<f64>(VENUE_TBL + <usize>(lv * 48) + 40);
      const sCap = load<f64>(VENUE_TBL + <usize>(sv * 48) + 40);
      const lUsed = load<f64>(VENUE_USED_MARGIN + <usize>(lv * 8));
      const sUsed = load<f64>(VENUE_USED_MARGIN + <usize>(sv * 8));
      if (lUsed + 10000.0 >= lCap || sUsed + 10000.0 >= sCap) continue;

      // Diminishing marginal yield from slippage concentration on curAlloc/cap
      const util = curAlloc / cap;
      const marginalApr = baseApr * (1.0 - 0.42 * util);
      if (marginalApr > bestMarginalApr) {
        bestMarginalApr = marginalApr;
        bestIdx = i;
      }
    }

    if (bestIdx < 0) break;

    const lv = load<i32>(CAND_LONG_V + <usize>(bestIdx * 4));
    const sv = load<i32>(CAND_SHORT_V + <usize>(bestIdx * 4));
    const asset = load<i32>(CAND_ASSET + <usize>(bestIdx * 4));
    const mReq = load<f64>(CAND_MARGIN_REQ + <usize>(bestIdx * 8));
    const curAlloc = load<f64>(CAND_ALLOC_USD + <usize>(bestIdx * 8));
    const cap = load<f64>(CAND_CAP_USD + <usize>(bestIdx * 8));
    const aUsed = load<f64>(ASSET_USED_NOTIONAL + <usize>(asset * 8));

    const lAvail = load<f64>(VENUE_TBL + <usize>(lv * 48) + 40) - load<f64>(VENUE_USED_MARGIN + <usize>(lv * 8));
    const sAvail = load<f64>(VENUE_TBL + <usize>(sv * 48) + 40) - load<f64>(VENUE_USED_MARGIN + <usize>(sv * 8));

    let notional = tranche;
    if (notional > cap - curAlloc) notional = cap - curAlloc;
    if (notional > assetCapUsd - aUsed) notional = assetCapUsd - aUsed;
    const eqNeededMax = remEquity / mReq;
    if (notional > eqNeededMax) notional = eqNeededMax;
    const lMax = (lv == sv) ? lAvail / mReq : (lAvail * 2.0) / mReq;
    const sMax = (lv == sv) ? sAvail / mReq : (sAvail * 2.0) / mReq;
    if (notional > lMax) notional = lMax;
    if (notional > sMax) notional = sMax;
    if (notional < 1000.0) break;

    const eqUsed = notional * mReq;
    store<f64>(CAND_ALLOC_USD + <usize>(bestIdx * 8), curAlloc + notional);
    store<f64>(ASSET_USED_NOTIONAL + <usize>(asset * 8), aUsed + notional);
    if (lv == sv) {
      store<f64>(VENUE_USED_MARGIN + <usize>(lv * 8), load<f64>(VENUE_USED_MARGIN + <usize>(lv * 8)) + eqUsed);
    } else {
      store<f64>(VENUE_USED_MARGIN + <usize>(lv * 8), load<f64>(VENUE_USED_MARGIN + <usize>(lv * 8)) + eqUsed * 0.5);
      store<f64>(VENUE_USED_MARGIN + <usize>(sv * 8), load<f64>(VENUE_USED_MARGIN + <usize>(sv * 8)) + eqUsed * 0.5);
    }
    remEquity -= eqUsed;
    weightedAprSum += eqUsed * bestMarginalApr;
  }

  const deployed = totalEquityUsd - remEquity;
  return deployed > 0.0 ? (weightedAprSum / totalEquityUsd) : 0.0;
}

@inline
function fnv1a(h: u64, v: u64): u64 {
  return (h ^ v) * 1099511628211;
}

export function benchmark(): u64 {
  initVenueTable();
  let h: u64 = 14695981039346656037;

  const seeds: StaticArray<u64> = [
    0x243F6A8885A308D3,
    0x13198A2E03707344,
    0xA4093822299F31D0,
    0x082EFA98EC4E6C89
  ];
  const biases: StaticArray<f64> = [4.5, 1.2, -3.2, 8.0];
  const bscales: StaticArray<f64> = [1.0, 0.7, 1.25, 1.6];
  const vmults: StaticArray<f64> = [1.0, 0.85, 1.5, 1.9];

  for (let r: i32 = 0; r < 4; r++) {
    populateMarketRegime(unchecked(seeds[r]), unchecked(biases[r]), unchecked(bscales[r]), unchecked(vmults[r]));
    const nCands = buildCarryCandidates(14.0 + <f64>r * 7.0, 0.0018);
    const portApr = solveWaterfillingPortfolio(nCands, 5.0e7, 8.0e6);

    h = fnv1a(h, <u64><i32>(portApr * 1.0e7));
    for (let i: i32 = 0; i < nCands; i++) {
      const alloc = load<f64>(CAND_ALLOC_USD + <usize>(i * 8));
      const gross = load<f64>(CAND_GROSS_APR + <usize>(i * 8));
      if (alloc > 0.0) {
        h = fnv1a(h, <u64>i);
        h = fnv1a(h, <u64><i64>alloc);
        h = fnv1a(h, <u64><i64>(gross * 1.0e6));
      }
    }
  }

  return h;
}
