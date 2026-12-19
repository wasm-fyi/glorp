// Cross-venue margin/fee schedule & basis-carry math

export const NUM_VENUES: i32 = 6;
export const NUM_ASSETS: i32 = 16;
export const NUM_PAIRS: i32 = NUM_VENUES * NUM_ASSETS; // 96 spot-perp markets

// Venue table stride = 6 f64 values:
// [0]=makerFee, [1]=takerFee, [2]=borrowApr, [3]=initMarginRatio, [4]=maintMarginRatio, [5]=venueEquityCapUSD
export const VENUE_TBL: usize = memory.data(NUM_VENUES * 6 * 8);

// Market quote SOA buffers (length NUM_PAIRS)
export const SPOT_PX: usize = memory.data(NUM_PAIRS * 8);
export const PERP_PX: usize = memory.data(NUM_PAIRS * 8);
export const FUND_8H: usize = memory.data(NUM_PAIRS * 8);
export const DEPTH_USD: usize = memory.data(NUM_PAIRS * 8);
export const VOL_ANNUAL: usize = memory.data(NUM_PAIRS * 8);

// Candidate strategies: cash-and-carry (spot vs perp on same venue) + cross-venue perp-perp
export const MAX_CANDS: i32 = NUM_PAIRS + NUM_ASSETS * 15; // 96 + 240 = 336
export const CAND_NET_APR: usize = memory.data(MAX_CANDS * 4); // f32 for SIMD scoring
export const CAND_GROSS_APR: usize = memory.data(MAX_CANDS * 8);
export const CAND_ALLOC_USD: usize = memory.data(MAX_CANDS * 8);
export const CAND_LONG_V: usize = memory.data(MAX_CANDS * 4);
export const CAND_SHORT_V: usize = memory.data(MAX_CANDS * 4);
export const CAND_ASSET: usize = memory.data(MAX_CANDS * 4);
export const CAND_CAP_USD: usize = memory.data(MAX_CANDS * 8);
export const CAND_MARGIN_REQ: usize = memory.data(MAX_CANDS * 8);

export const VENUE_USED_MARGIN: usize = memory.data(NUM_VENUES * 8);
export const ASSET_USED_NOTIONAL: usize = memory.data(NUM_ASSETS * 8);

@inline
function splitmix64(state: u64): u64 {
  let z = state + 0x9e3779b97f4a7c15;
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
  return z ^ (z >> 31);
}

export function initVenueTable(): void {
  // Realistic maker/taker fees (decimal), borrow APR, initial margin, maint margin, venue cap ($)
  const makers: StaticArray<f64> = [0.00020, 0.00018, 0.00015, 0.00010, 0.00010, 0.00005];
  const takers: StaticArray<f64> = [0.00050, 0.00055, 0.00050, 0.00045, 0.00035, 0.00040];
  const borrow: StaticArray<f64> = [0.045,   0.052,   0.048,   0.040,   0.065,   0.070];
  const imr: StaticArray<f64>    = [0.10,    0.12,    0.10,    0.15,    0.20,    0.20];
  const mmr: StaticArray<f64>    = [0.04,    0.05,    0.045,   0.06,    0.08,    0.08];
  const caps: StaticArray<f64>   = [1.8e7,   1.4e7,   1.5e7,   1.0e7,   0.8e7,   0.6e7];

  for (let v: i32 = 0; v < NUM_VENUES; v++) {
    const base = VENUE_TBL + <usize>(v * 48);
    store<f64>(base + 0, unchecked(makers[v]));
    store<f64>(base + 8, unchecked(takers[v]));
    store<f64>(base + 16, unchecked(borrow[v]));
    store<f64>(base + 24, unchecked(imr[v]));
    store<f64>(base + 32, unchecked(mmr[v]));
    store<f64>(base + 40, unchecked(caps[v]));
  }
}

export function populateMarketRegime(seed: u64, fundingBiasBps: f64, basisScale: f64, volMult: f64): void {
  let rng: u64 = seed;
  for (let a: i32 = 0; a < NUM_ASSETS; a++) {
    rng = splitmix64(rng);
    const basePx = 1.5 + <f64>((rng & 0xFFFF) as u32) * 0.85;
    const baseVol = (0.38 + 0.04 * <f64>a) * volMult;
    const assetFundTrend = fundingBiasBps + (<f64>((rng >> 16) & 0xFF) - 96.0) * 0.035;

    for (let v: i32 = 0; v < NUM_VENUES; v++) {
      const idx = a * NUM_VENUES + v;
      rng = splitmix64(rng);
      const u0 = <f64>((rng & 0xFFFF) as u32) / 65535.0;
      const u1 = <f64>(((rng >> 16) & 0xFFFF) as u32) / 65535.0;
      const u2 = <f64>(((rng >> 32) & 0xFFFF) as u32) / 65535.0;

      const spot = basePx * (0.9992 + 0.0016 * u0);
      const fund8h = (assetFundTrend + (u1 - 0.48) * 3.8) * 0.0001; // bps -> decimal per 8h
      const basis = (fund8h * 45.0 * basisScale) + (u2 - 0.5) * 0.0035;
      const perp = spot * (1.0 + basis);
      const depth = (2.5e6 + 1.8e7 * u0) / (1.0 + 0.12 * <f64>a) / (1.0 + 0.18 * <f64>v);

      const off = <usize>(idx * 8);
      store<f64>(SPOT_PX + off, spot);
      store<f64>(PERP_PX + off, perp);
      store<f64>(FUND_8H + off, fund8h);
      store<f64>(DEPTH_USD + off, depth);
      store<f64>(VOL_ANNUAL + off, baseVol);
    }
  }
}

export function buildCarryCandidates(horizonDays: f64, slippageK: f64): i32 {
  const annFactor = 365.0 / horizonDays;
  let cIdx: i32 = 0;

  // 1. Spot-vs-Perp Cash & Carry on each (asset, venue)
  for (let a: i32 = 0; a < NUM_ASSETS; a++) {
    for (let v: i32 = 0; v < NUM_VENUES; v++) {
      const mOff = <usize>((a * NUM_VENUES + v) * 8);
      const spot = load<f64>(SPOT_PX + mOff);
      const perp = load<f64>(PERP_PX + mOff);
      const fund8h = load<f64>(FUND_8H + mOff);
      const depth = load<f64>(DEPTH_USD + mOff);
      const vol = load<f64>(VOL_ANNUAL + mOff);

      const vBase = VENUE_TBL + <usize>(v * 48);
      const maker = load<f64>(vBase + 0);
      const taker = load<f64>(vBase + 8);
      const borrow = load<f64>(vBase + 16);
      const imr = load<f64>(vBase + 24);
      const mmr = load<f64>(vBase + 32);

      // Positive funding => long spot, short perp; negative funding => short spot (borrow), long perp
      const sign: f64 = fund8h >= 0.0 ? 1.0 : -1.0;
      const fundingApr = sign * fund8h * 3.0 * 365.0;
      const basisApr = sign * ((perp - spot) / spot) * annFactor;
      const borrowDrag = fund8h < 0.0 ? borrow : 0.0;

      // Round-trip entry (maker+taker) + exit (taker+taker) fee drag amortized
      const feeDrag = (maker + 3.0 * taker) * annFactor;
      // Margin buffer required: 1.0 (spot) + imr + 2.5*sigma*sqrt(1/365) liquidation buffer
      const liqBuf = 2.5 * vol * Math.sqrt(1.0 / 365.0);
      const marginRatio = 1.0 + imr + mmr + liqBuf;
      const maxNotional = depth * 0.35;
      const impactDrag = slippageK * Math.sqrt(0.20) * annFactor; // reference 20% slice impact

      const grossApr = fundingApr + basisApr;
      const netApr = (grossApr - borrowDrag - feeDrag - impactDrag) / marginRatio;

      store<f32>(CAND_NET_APR + <usize>(cIdx * 4), <f32>netApr);
      store<f64>(CAND_GROSS_APR + <usize>(cIdx * 8), grossApr);
      store<f64>(CAND_ALLOC_USD + <usize>(cIdx * 8), 0.0);
      store<i32>(CAND_LONG_V + <usize>(cIdx * 4), v);
      store<i32>(CAND_SHORT_V + <usize>(cIdx * 4), v);
      store<i32>(CAND_ASSET + <usize>(cIdx * 4), a);
      store<f64>(CAND_CAP_USD + <usize>(cIdx * 8), maxNotional);
      store<f64>(CAND_MARGIN_REQ + <usize>(cIdx * 8), marginRatio);
      cIdx++;
    }
  }

  // 2. Cross-venue Perp-vs-Perp funding & basis arbitrage (v1 < v2)
  for (let a: i32 = 0; a < NUM_ASSETS; a++) {
    for (let v1: i32 = 0; v1 < NUM_VENUES; v1++) {
      for (let v2: i32 = v1 + 1; v2 < NUM_VENUES; v2++) {
        const o1 = <usize>((a * NUM_VENUES + v1) * 8);
        const o2 = <usize>((a * NUM_VENUES + v2) * 8);
        const p1 = load<f64>(PERP_PX + o1);
        const p2 = load<f64>(PERP_PX + o2);
        const f1 = load<f64>(FUND_8H + o1);
        const f2 = load<f64>(FUND_8H + o2);
        const d1 = load<f64>(DEPTH_USD + o1);
        const d2 = load<f64>(DEPTH_USD + o2);
        const vol = load<f64>(VOL_ANNUAL + o1);

        // Short higher funding venue, long lower funding venue
        const shortV = f2 >= f1 ? v2 : v1;
        const longV = f2 >= f1 ? v1 : v2;
        const fShort = f2 >= f1 ? f2 : f1;
        const fLong = f2 >= f1 ? f1 : f2;
        const pShort = f2 >= f1 ? p2 : p1;
        const pLong = f2 >= f1 ? p1 : p2;

        const vbL = VENUE_TBL + <usize>(longV * 48);
        const vbS = VENUE_TBL + <usize>(shortV * 48);
        const feeDrag = (load<f64>(vbL) + load<f64>(vbL + 8) + load<f64>(vbS) + load<f64>(vbS + 8)) * annFactor;
        const liqBuf = 3.0 * vol * Math.sqrt(1.0 / 365.0);
        const marginRatio = load<f64>(vbL + 24) + load<f64>(vbS + 24) + liqBuf;

        const fundingSpreadApr = (fShort - fLong) * 3.0 * 365.0;
        const basisConvApr = ((pShort - pLong) / pLong) * annFactor;
        const grossApr = fundingSpreadApr + basisConvApr;
        const impactDrag = slippageK * Math.sqrt(0.25) * annFactor;
        const netApr = (grossApr - feeDrag - impactDrag) / marginRatio;
        const maxNotional = (d1 < d2 ? d1 : d2) * 0.25;

        store<f32>(CAND_NET_APR + <usize>(cIdx * 4), <f32>netApr);
        store<f64>(CAND_GROSS_APR + <usize>(cIdx * 8), grossApr);
        store<f64>(CAND_ALLOC_USD + <usize>(cIdx * 8), 0.0);
        store<i32>(CAND_LONG_V + <usize>(cIdx * 4), longV);
        store<i32>(CAND_SHORT_V + <usize>(cIdx * 4), shortV);
        store<i32>(CAND_ASSET + <usize>(cIdx * 4), a);
        store<f64>(CAND_CAP_USD + <usize>(cIdx * 8), maxNotional);
        store<f64>(CAND_MARGIN_REQ + <usize>(cIdx * 8), marginRatio);
        cIdx++;
      }
    }
  }
  return cIdx;
}
