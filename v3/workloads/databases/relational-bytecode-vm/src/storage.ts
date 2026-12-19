import {
  NUM_CUSTOMERS,
  NUM_PRODUCTS,
  NUM_ORDERS,
  MAX_SORTER_ROWS,
  MAX_EPH_SLOTS,
  MAX_AGG_BUCKETS,
  TBL_CUSTOMERS,
  TBL_PRODUCTS,
  TBL_ORDERS,
  IDX_ORDERS_CUST,
  IDX_ORDERS_DAY,
  IDX_CUST_REGION,
} from "./types";
import { simdUpdateMinMaxF64 } from "./simd_ops";

// ============================================================================
// Static Linear Memory Relational Storage (Zero Heap Leaks Across Invocations)
// ============================================================================

// Table 0: CUSTOMERS (1024 rows, columnar layout for fast scans + SIMD)
export const CUST_ID = memory.data(NUM_CUSTOMERS * 4);
export const CUST_REGION = memory.data(NUM_CUSTOMERS * 4);
export const CUST_TIER = memory.data(NUM_CUSTOMERS * 4);
export const CUST_CREDIT = memory.data(NUM_CUSTOMERS * 4);
export const CUST_BALANCE = memory.data(NUM_CUSTOMERS * 8);
export const CUST_COHORT = memory.data(NUM_CUSTOMERS * 4);

// Table 1: PRODUCTS (256 rows + 16-byte aligned feature vectors)
export const PROD_ID = memory.data(NUM_PRODUCTS * 4);
export const PROD_CATEGORY = memory.data(NUM_PRODUCTS * 4);
export const PROD_COST = memory.data(NUM_PRODUCTS * 4);
export const PROD_MARGIN = memory.data(NUM_PRODUCTS * 4);
export const PROD_FEATURES = memory.data(NUM_PRODUCTS * 16);

// Query Feature Weight Profiles & Swizzle Permutations (4 profiles x 16 bytes)
export const QUERY_WEIGHTS = memory.data(4 * 16);
export const QUERY_PERMS = memory.data(4 * 16);

// Table 2: ORDERS (4096 rows, columnar layout enabling 4-wide SIMD filtering!)
export const ORD_ID = memory.data(NUM_ORDERS * 4);
export const ORD_CUST = memory.data(NUM_ORDERS * 4);
export const ORD_PROD = memory.data(NUM_ORDERS * 4);
export const ORD_QTY = memory.data(NUM_ORDERS * 4);
export const ORD_PRICE = memory.data(NUM_ORDERS * 4);
export const ORD_DISC = memory.data(NUM_ORDERS * 4);
export const ORD_STATUS = memory.data(NUM_ORDERS * 4);
export const ORD_DAY = memory.data(NUM_ORDERS * 4);

// Secondary Sorted B-Tree-Style Indexes: packed (key: i32, rowid: i32) = 8 bytes/entry
export const IDX_OC_BUF = memory.data(NUM_ORDERS * 8);
export const IDX_OD_BUF = memory.data(NUM_ORDERS * 8);
export const IDX_CR_BUF = memory.data(NUM_CUSTOMERS * 8);
const IDX_TMP_BUF = memory.data(NUM_ORDERS * 8);

// Ephemeral Open-Addressing Key-Value Set (for semi-joins / materialized subqueries)
const EPH_USED = memory.data(MAX_EPH_SLOTS);
const EPH_KEYS = memory.data(MAX_EPH_SLOTS * 8);
const EPH_VALS = memory.data(MAX_EPH_SLOTS * 8);

// Ephemeral Sorter Buffer (4 x i64 per row = 32 bytes/row) + MergeSort scratch
const SORT_BUF = memory.data(MAX_SORTER_ROWS * 32);
const SORT_TMP = memory.data(MAX_SORTER_ROWS * 32);
export let sorterCount: i32 = 0;
export let sorterAsc: i32 = 0;

// Hash Aggregation Table (128 buckets: used(u8), key(i64), count(i64), sum1(i64), sum2(i64), minmax(2 x f64))
const AGG_USED = memory.data(MAX_AGG_BUCKETS);
const AGG_KEYS = memory.data(MAX_AGG_BUCKETS * 8);
const AGG_CNT = memory.data(MAX_AGG_BUCKETS * 8);
const AGG_SUM1 = memory.data(MAX_AGG_BUCKETS * 8);
const AGG_SUM2 = memory.data(MAX_AGG_BUCKETS * 8);
const AGG_MINMAX = memory.data(MAX_AGG_BUCKETS * 16); // aligned [min, max] f64 pairs

let rngState: u64 = 0;

@inline
function nextRng(): u64 {
  rngState += 0x9e3779b97f4a7c15;
  let z = rngState;
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
  return z ^ (z >> 31);
}

// Bottom-up merge sort on packed (key: i32, rowid: i32) index array
function sortIndexPairs(buf: usize, n: i32): void {
  let width: i32 = 1;
  while (width < n) {
    let i: i32 = 0;
    while (i < n) {
      const left = i;
      const mid = i + width < n ? i + width : n;
      const right = i + width * 2 < n ? i + width * 2 : n;

      let l = left;
      let r = mid;
      let out = left;
      while (l < mid && r < right) {
        const lk = load<i32>(buf + (<usize>l << 3));
        const lr = load<i32>(buf + (<usize>l << 3) + 4);
        const rk = load<i32>(buf + (<usize>r << 3));
        const rr = load<i32>(buf + (<usize>r << 3) + 4);
        if (lk < rk || (lk == rk && lr <= rr)) {
          store<u64>(IDX_TMP_BUF + (<usize>out << 3), load<u64>(buf + (<usize>l << 3)));
          l++;
        } else {
          store<u64>(IDX_TMP_BUF + (<usize>out << 3), load<u64>(buf + (<usize>r << 3)));
          r++;
        }
        out++;
      }
      while (l < mid) {
        store<u64>(IDX_TMP_BUF + (<usize>out << 3), load<u64>(buf + (<usize>l << 3)));
        l++;
        out++;
      }
      while (r < right) {
        store<u64>(IDX_TMP_BUF + (<usize>out << 3), load<u64>(buf + (<usize>r << 3)));
        r++;
        out++;
      }
      i += width * 2;
    }
    memory.copy(buf, IDX_TMP_BUF, <usize>n << 3);
    width <<= 1;
  }
}

export function storageResetAndPopulate(): void {
  rngState = 0x243f6a8885a308d3;

  // 1. Populate CUSTOMERS (1024 rows)
  for (let i: i32 = 0; i < NUM_CUSTOMERS; i++) {
    const r = nextRng();
    const off4 = <usize>i << 2;
    const off8 = <usize>i << 3;
    const region = <i32>(r & 15);
    const tier = 1 + <i32>((r >> 4) % 5);
    const credit = 500 + <i32>((r >> 12) % 351);
    const bal = <i64>(25000 + ((r >> 22) % 975000));
    const cohort = <i32>((r >> 40) & 31);

    store<i32>(CUST_ID + off4, i);
    store<i32>(CUST_REGION + off4, region);
    store<i32>(CUST_TIER + off4, tier);
    store<i32>(CUST_CREDIT + off4, credit);
    store<i64>(CUST_BALANCE + off8, bal);
    store<i32>(CUST_COHORT + off4, cohort);

    store<i32>(IDX_CR_BUF + off8, region);
    store<i32>(IDX_CR_BUF + off8 + 4, i);
  }

  // 2. Populate PRODUCTS (256 rows + 16-byte signed feature vectors)
  for (let i: i32 = 0; i < NUM_PRODUCTS; i++) {
    const r = nextRng();
    const off4 = <usize>i << 2;
    const cat = <i32>(r & 15);
    const cost = 400 + <i32>((r >> 8) % 8500);
    const margin = 1200 + <i32>((r >> 22) % 3800);

    store<i32>(PROD_ID + off4, i);
    store<i32>(PROD_CATEGORY + off4, cat);
    store<i32>(PROD_COST + off4, cost);
    store<i32>(PROD_MARGIN + off4, margin);

    const fbase = PROD_FEATURES + (<usize>i << 4);
    let r2 = nextRng();
    for (let k: i32 = 0; k < 16; k++) {
      if (k == 8) r2 = nextRng();
      const b = <i8>((<i32>((r2 >> (<u64>((k & 7) * 8))) & 0x7f)) - 64);
      store<i8>(fbase + <usize>k, b);
    }
  }

  // Populate 4 Query Weight Profiles (weights strictly 0..127, perms strictly 0..15)
  for (let p: i32 = 0; p < 4; p++) {
    const wbase = QUERY_WEIGHTS + (<usize>p << 4);
    const pbase = QUERY_PERMS + (<usize>p << 4);
    const r1 = nextRng();
    const r2 = nextRng();
    for (let k: i32 = 0; k < 16; k++) {
      const src = k < 8 ? r1 : r2;
      const w = <u8>((src >> (<u64>((k & 7) * 8))) & 0x3f); // [0..63] <= 127
      store<u8>(wbase + <usize>k, w);
      store<u8>(pbase + <usize>k, <u8>((k * 5 + p * 3) & 15)); // [0..15]
    }
  }

  // 3. Populate ORDERS (4096 rows)
  for (let i: i32 = 0; i < NUM_ORDERS; i++) {
    const r = nextRng();
    const r2 = nextRng();
    const off4 = <usize>i << 2;
    const off8 = <usize>i << 3;

    const cust = <i32>(r & 1023);
    const prod = <i32>((r >> 10) & 255);
    const qty = 1 + <i32>((r >> 18) % 12);
    const prodCost = load<i32>(PROD_COST + (<usize>prod << 2));
    const prodMargin = load<i32>(PROD_MARGIN + (<usize>prod << 2));
    const price = prodCost + <i32>((<i64>prodCost * <i64>prodMargin) / 10000);
    const disc = <i32>((r2 & 15) * 125); // 0..1875 bp
    const status = <i32>((r2 >> 8) % 6);
    const day = 1 + <i32>((r2 >> 16) % 730);

    store<i32>(ORD_ID + off4, i);
    store<i32>(ORD_CUST + off4, cust);
    store<i32>(ORD_PROD + off4, prod);
    store<i32>(ORD_QTY + off4, qty);
    store<i32>(ORD_PRICE + off4, price);
    store<i32>(ORD_DISC + off4, disc);
    store<i32>(ORD_STATUS + off4, status);
    store<i32>(ORD_DAY + off4, day);

    // Index entries
    store<i32>(IDX_OC_BUF + off8, cust);
    store<i32>(IDX_OC_BUF + off8 + 4, i);
    store<i32>(IDX_OD_BUF + off8, day);
    store<i32>(IDX_OD_BUF + off8 + 4, i);
  }

  // 4. Sort secondary B-Tree index arrays
  sortIndexPairs(IDX_OC_BUF, NUM_ORDERS);
  sortIndexPairs(IDX_OD_BUF, NUM_ORDERS);
  sortIndexPairs(IDX_CR_BUF, NUM_CUSTOMERS);

  // Reset ephemeral structures
  ephemeralReset();
  sorterReset(0);
  hashAggReset();
}

@inline
export function tableRowCount(tbl: i32): i32 {
  if (tbl == TBL_CUSTOMERS) return NUM_CUSTOMERS;
  if (tbl == TBL_PRODUCTS) return NUM_PRODUCTS;
  if (tbl == TBL_ORDERS) return NUM_ORDERS;
  return 0;
}

@inline
export function tableReadCol(tbl: i32, rowid: i32, col: i32): i64 {
  const off4 = <usize>rowid << 2;
  if (tbl == TBL_ORDERS) {
    switch (col) {
      case 0: return <i64>load<i32>(ORD_ID + off4);
      case 1: return <i64>load<i32>(ORD_CUST + off4);
      case 2: return <i64>load<i32>(ORD_PROD + off4);
      case 3: return <i64>load<i32>(ORD_QTY + off4);
      case 4: return <i64>load<i32>(ORD_PRICE + off4);
      case 5: return <i64>load<i32>(ORD_DISC + off4);
      case 6: return <i64>load<i32>(ORD_STATUS + off4);
      case 7: return <i64>load<i32>(ORD_DAY + off4);
      default: return 0;
    }
  } else if (tbl == TBL_CUSTOMERS) {
    switch (col) {
      case 0: return <i64>load<i32>(CUST_ID + off4);
      case 1: return <i64>load<i32>(CUST_REGION + off4);
      case 2: return <i64>load<i32>(CUST_TIER + off4);
      case 3: return <i64>load<i32>(CUST_CREDIT + off4);
      case 4: return load<i64>(CUST_BALANCE + (<usize>rowid << 3));
      case 5: return <i64>load<i32>(CUST_COHORT + off4);
      default: return 0;
    }
  } else if (tbl == TBL_PRODUCTS) {
    switch (col) {
      case 0: return <i64>load<i32>(PROD_ID + off4);
      case 1: return <i64>load<i32>(PROD_CATEGORY + off4);
      case 2: return <i64>load<i32>(PROD_COST + off4);
      case 3: return <i64>load<i32>(PROD_MARGIN + off4);
      default: return 0;
    }
  }
  return 0;
}

@inline
export function indexBuf(idxId: i32): usize {
  if (idxId == IDX_ORDERS_CUST) return IDX_OC_BUF;
  if (idxId == IDX_ORDERS_DAY) return IDX_OD_BUF;
  return IDX_CR_BUF;
}

@inline
export function indexCount(idxId: i32): i32 {
  if (idxId == IDX_CUST_REGION) return NUM_CUSTOMERS;
  return NUM_ORDERS;
}

export function indexSeekGe(idxId: i32, targetKey: i32): i32 {
  const buf = indexBuf(idxId);
  const n = indexCount(idxId);
  let lo: i32 = 0;
  let hi: i32 = n;
  while (lo < hi) {
    const mid = lo + ((hi - lo) >> 1);
    const k = load<i32>(buf + (<usize>mid << 3));
    if (k < targetKey) lo = mid + 1;
    else hi = mid;
  }
  return lo;
}

// ============================================================================
// Ephemeral Open-Addressing Table
// ============================================================================
export function ephemeralReset(): void {
  memory.fill(EPH_USED, 0, MAX_EPH_SLOTS);
}

export function ephemeralInsert(key: i64, val: i64): void {
  const mask: u32 = <u32>(MAX_EPH_SLOTS - 1);
  let slot: u32 = <u32>((<u64>key * 0x9e3779b97f4a7c15) >> 53) & mask;
  for (let probe: i32 = 0; probe < MAX_EPH_SLOTS; probe++) {
    if (load<u8>(EPH_USED + <usize>slot) == 0) {
      store<u8>(EPH_USED + <usize>slot, 1);
      store<i64>(EPH_KEYS + (<usize>slot << 3), key);
      store<i64>(EPH_VALS + (<usize>slot << 3), val);
      return;
    }
    if (load<i64>(EPH_KEYS + (<usize>slot << 3)) == key) {
      store<i64>(EPH_VALS + (<usize>slot << 3), val);
      return;
    }
    slot = (slot + 1) & mask;
  }
}

export function ephemeralExists(key: i64): bool {
  const mask: u32 = <u32>(MAX_EPH_SLOTS - 1);
  let slot: u32 = <u32>((<u64>key * 0x9e3779b97f4a7c15) >> 53) & mask;
  for (let probe: i32 = 0; probe < MAX_EPH_SLOTS; probe++) {
    if (load<u8>(EPH_USED + <usize>slot) == 0) return false;
    if (load<i64>(EPH_KEYS + (<usize>slot << 3)) == key) return true;
    slot = (slot + 1) & mask;
  }
  return false;
}

// ============================================================================
// Ephemeral Sorter (4 x i64 records, stable bottom-up MergeSort)
// ============================================================================
export function sorterReset(asc: i32): void {
  sorterCount = 0;
  sorterAsc = asc;
}

export function sorterInsert(k1: i64, k2: i64, v1: i64, v2: i64): void {
  if (sorterCount >= MAX_SORTER_ROWS) return;
  const off = <usize>sorterCount << 5;
  store<i64>(SORT_BUF + off, k1);
  store<i64>(SORT_BUF + off + 8, k2);
  store<i64>(SORT_BUF + off + 16, v1);
  store<i64>(SORT_BUF + off + 24, v2);
  sorterCount++;
}

@inline
function sorterLess(aOff: usize, bOff: usize): bool {
  const ak1 = load<i64>(SORT_BUF + aOff);
  const bk1 = load<i64>(SORT_BUF + bOff);
  if (ak1 != bk1) {
    return sorterAsc != 0 ? ak1 < bk1 : ak1 > bk1;
  }
  const ak2 = load<i64>(SORT_BUF + aOff + 8);
  const bk2 = load<i64>(SORT_BUF + bOff + 8);
  return ak2 <= bk2;
}

export function sorterSort(): void {
  const n = sorterCount;
  let width: i32 = 1;
  while (width < n) {
    let i: i32 = 0;
    while (i < n) {
      const left = i;
      const mid = i + width < n ? i + width : n;
      const right = i + width * 2 < n ? i + width * 2 : n;
      let l = left;
      let r = mid;
      let out = left;
      while (l < mid && r < right) {
        const loff = <usize>l << 5;
        const roff = <usize>r << 5;
        if (sorterLess(loff, roff)) {
          memory.copy(SORT_TMP + (<usize>out << 5), SORT_BUF + loff, 32);
          l++;
        } else {
          memory.copy(SORT_TMP + (<usize>out << 5), SORT_BUF + roff, 32);
          r++;
        }
        out++;
      }
      while (l < mid) {
        memory.copy(SORT_TMP + (<usize>out << 5), SORT_BUF + (<usize>l << 5), 32);
        l++;
        out++;
      }
      while (r < right) {
        memory.copy(SORT_TMP + (<usize>out << 5), SORT_BUF + (<usize>r << 5), 32);
        r++;
        out++;
      }
      i += width * 2;
    }
    memory.copy(SORT_BUF, SORT_TMP, <usize>n << 5);
    width <<= 1;
  }
}

@inline
export function sorterLoadField(rowIdx: i32, fieldIdx: i32): i64 {
  return load<i64>(SORT_BUF + (<usize>rowIdx << 5) + (<usize>fieldIdx << 3));
}

// ============================================================================
// Hash Aggregation Table (uses Wasm 3.0 Relaxed-SIMD min/max accumulators)
// ============================================================================
export function hashAggReset(): void {
  memory.fill(AGG_USED, 0, MAX_AGG_BUCKETS);
}

export function hashAggStep(groupKey: i64, add1: i64, add2: i64, metricF64: f64): void {
  const mask: u32 = <u32>(MAX_AGG_BUCKETS - 1);
  let slot: u32 = <u32>((<u64>groupKey * 0x9e3779b97f4a7c15) >> 57) & mask;
  for (let probe: i32 = 0; probe < MAX_AGG_BUCKETS; probe++) {
    const used = load<u8>(AGG_USED + <usize>slot);
    if (used == 0) {
      store<u8>(AGG_USED + <usize>slot, 1);
      store<i64>(AGG_KEYS + (<usize>slot << 3), groupKey);
      store<i64>(AGG_CNT + (<usize>slot << 3), 1);
      store<i64>(AGG_SUM1 + (<usize>slot << 3), add1);
      store<i64>(AGG_SUM2 + (<usize>slot << 3), add2);
      const mmPtr = AGG_MINMAX + (<usize>slot << 4);
      store<f64>(mmPtr, metricF64);
      store<f64>(mmPtr + 8, metricF64);
      return;
    }
    if (load<i64>(AGG_KEYS + (<usize>slot << 3)) == groupKey) {
      const off8 = <usize>slot << 3;
      store<i64>(AGG_CNT + off8, load<i64>(AGG_CNT + off8) + 1);
      store<i64>(AGG_SUM1 + off8, load<i64>(AGG_SUM1 + off8) + add1);
      store<i64>(AGG_SUM2 + off8, load<i64>(AGG_SUM2 + off8) + add2);
      // Relaxed-SIMD dual min/max update on positive finite f64 metric
      simdUpdateMinMaxF64(AGG_MINMAX + (<usize>slot << 4), metricF64);
      return;
    }
    slot = (slot + 1) & mask;
  }
}

export function hashAggNextValid(startSlot: i32): i32 {
  for (let s = startSlot; s < MAX_AGG_BUCKETS; s++) {
    if (load<u8>(AGG_USED + <usize>s) != 0) return s;
  }
  return -1;
}

@inline export function hashAggKey(slot: i32): i64 { return load<i64>(AGG_KEYS + (<usize>slot << 3)); }
@inline export function hashAggCnt(slot: i32): i64 { return load<i64>(AGG_CNT + (<usize>slot << 3)); }
@inline export function hashAggSum1(slot: i32): i64 { return load<i64>(AGG_SUM1 + (<usize>slot << 3)); }
@inline export function hashAggSum2(slot: i32): i64 { return load<i64>(AGG_SUM2 + (<usize>slot << 3)); }
@inline export function hashAggMin(slot: i32): f64 { return load<f64>(AGG_MINMAX + (<usize>slot << 4)); }
@inline export function hashAggMax(slot: i32): f64 { return load<f64>(AGG_MINMAX + (<usize>slot << 4) + 8); }
