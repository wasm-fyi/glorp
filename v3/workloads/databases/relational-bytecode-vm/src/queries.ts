import * as T from "./types";
import { vmResetProgram, emitOp, patchP2, vmExecute, progLen } from "./vm";

// ============================================================================
// Compiled SQL Query Plans (Emitted as SQLite-VDBE Register Bytecode Programs)
// ============================================================================

/**
 * Q1: Vectorized 4-Wide Relaxed-SIMD Filtered Scan + Hash Aggregation + Sorter
 *   SELECT status, COUNT(*), SUM(qty * unit_price), MIN(unit_price), MAX(unit_price)
 *   FROM orders
 *   WHERE order_day BETWEEN 90 AND 620 AND qty >= 2
 *   GROUP BY status
 *   ORDER BY SUM(qty * unit_price) DESC
 */
export function runQuery1SimdAggSort(): void {
  vmResetProgram();

  // Registers:
  // r0=loop_pos, r1=batch_mask, r2=lane_i, r3=bit_test, r4=const_1, r5=const_4, r6=const_4096
  // r10=status, r11=qty, r12=price, r13=rev, r14=disc
  // r20..r25 = hash-agg / sorter staging
  emitOp(T.OP_OPEN_READ, 0, T.TBL_ORDERS);
  emitOp(T.OP_HASH_AGG_OPEN, 1);
  emitOp(T.OP_SORTER_OPEN, 2, 0); // DESC

  emitOp(T.OP_INTEGER, 0, 0, 0, 0);    // r0 = 0 (batch base rowid)
  emitOp(T.OP_INTEGER, 4, 0, 0, 1);    // r4 = 1
  emitOp(T.OP_INTEGER, 5, 0, 0, 4);    // r5 = 4
  emitOp(T.OP_INTEGER, 6, 0, 0, T.NUM_ORDERS); // r6 = 4096
  emitOp(T.OP_INTEGER, 7, 0, 0, 2);    // r7 = 2

  const batchLoop = progLen;
  const doneBatchJump = emitOp(T.OP_GE, 0, 0, 6); // if r0 >= 4096 goto afterScan

  // Seek cursor 0 to batch base r0 and run Wasm 3.0 Relaxed-SIMD 4-wide predicate!
  emitOp(T.OP_SEEK_ROWID, 0, doneBatchJump, 0);
  emitOp(T.OP_SIMD_BATCH_FILTER, 0, 90, 620, 1, 2); // mask -> r1
  const skipWholeBatch = emitOp(T.OP_IFNOT, 1, 0);  // if mask == 0 skip all 4 rows!

  // Check each of the 4 lanes in r1
  emitOp(T.OP_INTEGER, 2, 0, 0, 0); // r2 = lane 0..3
  const laneLoop = progLen;
  const doneLanes = emitOp(T.OP_GE, 2, 0, 5); // if r2 >= 4 goto nextBatch

  emitOp(T.OP_REM, 1, 7, 3);  // r3 = r1 % 2
  emitOp(T.OP_DIV, 1, 7, 1);  // r1 = r1 / 2
  const laneMiss = emitOp(T.OP_IFNOT, 3, 0); // if bit == 0 skip lane

  // Seek cursor 0 to r0 + r2 and step hash aggregate
  emitOp(T.OP_ADD, 0, 2, 8);
  emitOp(T.OP_SEEK_ROWID, 0, doneBatchJump, 8);
  emitOp(T.OP_COLUMN, 0, 6, 20); // r20 = status (group key)
  emitOp(T.OP_COLUMN, 0, 3, 11); // r11 = qty
  emitOp(T.OP_COLUMN, 0, 4, 12); // r12 = unit_price
  emitOp(T.OP_MUL, 11, 12, 21);  // r21 = qty * unit_price (sum1)
  emitOp(T.OP_COPY, 11, 22);     // r22 = qty (sum2)
  emitOp(T.OP_COPY, 12, 23);     // r23 = unit_price (f64 min/max via relaxed_min/max!)
  emitOp(T.OP_HASH_AGG_STEP, 1, 20);

  const laneCont = progLen;
  patchP2(laneMiss, laneCont);
  emitOp(T.OP_ADD_IMM, 2, 0, 0, 1);
  emitOp(T.OP_GOTO, 0, laneLoop);

  const nextBatch = progLen;
  patchP2(skipWholeBatch, nextBatch);
  patchP2(doneLanes, nextBatch);
  emitOp(T.OP_ADD_IMM, 0, 0, 0, 4);
  emitOp(T.OP_GOTO, 0, batchLoop);

  // Feed grouped buckets into ephemeral sorter ordered by revenue DESC
  const afterScan = progLen;
  patchP2(doneBatchJump, afterScan);
  const emptyAgg = emitOp(T.OP_HASH_AGG_REWIND, 1, 0);

  const aggLoop = progLen;
  emitOp(T.OP_HASH_AGG_DATA, 1, 20); // r20=status, r21=cnt, r22=rev, r23=qty_sum, r24=minP, r25=maxP
  emitOp(T.OP_COPY, 22, 30); // sort k1 = revenue
  emitOp(T.OP_COPY, 20, 31); // sort k2 = status
  emitOp(T.OP_COPY, 21, 32); // v1 = count
  emitOp(T.OP_ADD, 24, 25, 33); // v2 = minPrice + maxPrice
  emitOp(T.OP_SORTER_INSERT, 2, 30);
  emitOp(T.OP_HASH_AGG_NEXT, 1, aggLoop);

  const sortPhase = progLen;
  patchP2(emptyAgg, sortPhase);
  const emptySort = emitOp(T.OP_SORTER_SORT, 2, 0);

  const emitLoop = progLen;
  emitOp(T.OP_SORTER_DATA, 2, 30);
  emitOp(T.OP_RESULT_ROW, 30, 4);
  emitOp(T.OP_SORTER_NEXT, 2, emitLoop);

  const endPc = progLen;
  patchP2(emptySort, endPc);
  emitOp(T.OP_CLOSE, 0);
  emitOp(T.OP_HALT);

  vmExecute();
}

/**
 * Q2: Indexed Nested-Loop Join (CUSTOMERS ⋈ ORDERS via IDX_ORDERS_CUST)
 *   SELECT c.region_id, COUNT(*), SUM(o.qty * o.unit_price * (10000 - o.discount_bp) / 10000)
 *   FROM customers c
 *   JOIN orders o ON o.cust_id = c.cust_id
 *   WHERE c.tier >= 3
 *   GROUP BY c.region_id
 *   ORDER BY SUM DESC
 */
export function runQuery2IndexedJoin(): void {
  vmResetProgram();

  emitOp(T.OP_OPEN_READ, 0, T.TBL_CUSTOMERS);
  emitOp(T.OP_OPEN_INDEX, 1, T.IDX_ORDERS_CUST);
  emitOp(T.OP_OPEN_READ, 2, T.TBL_ORDERS);
  emitOp(T.OP_HASH_AGG_OPEN, 3);
  emitOp(T.OP_SORTER_OPEN, 4, 0); // DESC

  emitOp(T.OP_INTEGER, 40, 0, 0, 3);     // min tier = 3
  emitOp(T.OP_INTEGER, 41, 0, 0, 10000); // basis points denom

  const emptyCust = emitOp(T.OP_REWIND, 0, 0);
  const custLoop = progLen;
  emitOp(T.OP_COLUMN, 0, 2, 1); // r1 = c.tier
  const skipCust = emitOp(T.OP_LT, 1, 0, 40); // if tier < 3 next customer

  emitOp(T.OP_COLUMN, 0, 0, 2); // r2 = c.cust_id
  emitOp(T.OP_COLUMN, 0, 1, 3); // r3 = c.region_id

  // Index seek on IDX_ORDERS_CUST for cust_id >= r2
  const noOrders = emitOp(T.OP_SEEK_GE, 1, 0, 2);
  const idxLoop = progLen;
  emitOp(T.OP_IDX_KEY, 1, 4);   // r4 = idx.cust_id
  const doneIdx = emitOp(T.OP_NE, 4, 0, 2); // stop when idx key != c.cust_id

  emitOp(T.OP_IDX_ROWID, 1, 5); // r5 = order_rowid
  emitOp(T.OP_SEEK_ROWID, 2, doneIdx, 5);

  emitOp(T.OP_COLUMN, 2, 3, 6); // r6 = qty
  emitOp(T.OP_COLUMN, 2, 4, 7); // r7 = unit_price
  emitOp(T.OP_COLUMN, 2, 5, 8); // r8 = discount_bp

  emitOp(T.OP_MUL, 6, 7, 9);    // r9 = gross
  emitOp(T.OP_SUB, 41, 8, 10);  // r10 = 10000 - disc
  emitOp(T.OP_MUL, 9, 10, 11);
  emitOp(T.OP_DIV, 11, 41, 12); // r12 = net_amount

  emitOp(T.OP_COPY, 3, 20);     // group = region_id
  emitOp(T.OP_COPY, 12, 21);    // sum1 = net_amount
  emitOp(T.OP_COPY, 9, 22);     // sum2 = gross
  emitOp(T.OP_COPY, 12, 23);    // min/max net_amount
  emitOp(T.OP_HASH_AGG_STEP, 3, 20);

  emitOp(T.OP_NEXT, 1, idxLoop);

  const nextCust = progLen;
  patchP2(skipCust, nextCust);
  patchP2(noOrders, nextCust);
  patchP2(doneIdx, nextCust);
  emitOp(T.OP_NEXT, 0, custLoop);

  const afterJoin = progLen;
  patchP2(emptyCust, afterJoin);
  const emptyAgg = emitOp(T.OP_HASH_AGG_REWIND, 3, 0);
  const aggLoop = progLen;
  emitOp(T.OP_HASH_AGG_DATA, 3, 20);
  emitOp(T.OP_COPY, 22, 30); // k1 = sum(net_amount)
  emitOp(T.OP_COPY, 20, 31); // k2 = region_id
  emitOp(T.OP_COPY, 21, 32); // v1 = count
  emitOp(T.OP_COPY, 23, 33); // v2 = sum(gross)
  emitOp(T.OP_SORTER_INSERT, 4, 30);
  emitOp(T.OP_HASH_AGG_NEXT, 3, aggLoop);

  const sortPc = progLen;
  patchP2(emptyAgg, sortPc);
  const emptySort = emitOp(T.OP_SORTER_SORT, 4, 0);
  const emitLoop = progLen;
  emitOp(T.OP_SORTER_DATA, 4, 30);
  emitOp(T.OP_RESULT_ROW, 30, 4);
  emitOp(T.OP_SORTER_NEXT, 4, emitLoop);

  const haltPc = progLen;
  patchP2(emptySort, haltPc);
  emitOp(T.OP_HALT);

  vmExecute();
}

/**
 * Q3: 3-Way Join + Relaxed-SIMD 16-Feature Product Scoring + Top-64 Ephemeral Sorter
 *   SELECT o.order_id, c.cust_id, p.category_id, SCORE_SIMD(p.features)
 *   FROM orders o
 *   JOIN products p ON p.prod_id = o.prod_id
 *   JOIN customers c ON c.cust_id = o.cust_id
 *   WHERE o.status <= 2 AND c.credit_score >= 650
 *   ORDER BY score DESC
 *   LIMIT 64
 */
export function runQuery3ThreeWaySimdTopK(): void {
  vmResetProgram();

  emitOp(T.OP_OPEN_READ, 0, T.TBL_ORDERS);
  emitOp(T.OP_OPEN_READ, 1, T.TBL_PRODUCTS);
  emitOp(T.OP_OPEN_READ, 2, T.TBL_CUSTOMERS);
  emitOp(T.OP_SORTER_OPEN, 3, 0); // DESC

  emitOp(T.OP_INTEGER, 40, 0, 0, 2);   // max status
  emitOp(T.OP_INTEGER, 41, 0, 0, 650); // min credit_score
  emitOp(T.OP_INTEGER, 42, 0, 0, 64);  // LIMIT 64

  const emptyOrd = emitOp(T.OP_REWIND, 0, 0);
  const ordLoop = progLen;
  emitOp(T.OP_COLUMN, 0, 6, 1); // r1 = status
  const skipStatus = emitOp(T.OP_GT, 1, 0, 40);

  emitOp(T.OP_COLUMN, 0, 1, 2); // r2 = cust_id
  const badCust = emitOp(T.OP_SEEK_ROWID, 2, 0, 2);
  emitOp(T.OP_COLUMN, 2, 3, 3); // r3 = credit_score
  const skipCredit = emitOp(T.OP_LT, 3, 0, 41);

  emitOp(T.OP_COLUMN, 0, 2, 4); // r4 = prod_id
  const badProd = emitOp(T.OP_SEEK_ROWID, 1, 0, 4);
  emitOp(T.OP_COLUMN, 1, 1, 5); // r5 = category_id
  emitOp(T.OP_COLUMN, 0, 0, 6); // r6 = order_id
  emitOp(T.OP_COLUMN, 0, 3, 7); // r7 = qty

  // Relaxed-SIMD 16-byte feature swizzle + i8x16*i7x16 dot product!
  emitOp(T.OP_SIMD_SCORE_PROD, 4, 1, 10, 5000); // r10 = feature score
  emitOp(T.OP_ADD, 10, 3, 10);                  // boost by customer credit score
  emitOp(T.OP_MUL, 7, 10, 20);                  // k1 = qty * composite_score
  emitOp(T.OP_COPY, 6, 21);                     // k2 = order_id
  emitOp(T.OP_COPY, 2, 22);                     // v1 = cust_id
  emitOp(T.OP_COPY, 5, 23);                     // v2 = category_id
  emitOp(T.OP_SORTER_INSERT, 3, 20);

  const nextOrd = progLen;
  patchP2(skipStatus, nextOrd);
  patchP2(badCust, nextOrd);
  patchP2(skipCredit, nextOrd);
  patchP2(badProd, nextOrd);
  emitOp(T.OP_NEXT, 0, ordLoop);

  const sortPc = progLen;
  patchP2(emptyOrd, sortPc);
  const emptySort = emitOp(T.OP_SORTER_SORT, 3, 0);

  emitOp(T.OP_INTEGER, 43, 0, 0, 0); // emitted counter = 0
  const emitLoop = progLen;
  const limitHit = emitOp(T.OP_GE, 43, 0, 42);
  emitOp(T.OP_SORTER_DATA, 3, 20);
  emitOp(T.OP_RESULT_ROW, 20, 4);
  emitOp(T.OP_ADD_IMM, 43, 0, 0, 1);
  emitOp(T.OP_SORTER_NEXT, 3, emitLoop);

  const haltPc = progLen;
  patchP2(emptySort, haltPc);
  patchP2(limitHit, haltPc);
  emitOp(T.OP_HALT);

  vmExecute();
}

/**
 * Q4: Index Range Scan (IDX_ORDERS_DAY) + Ephemeral Materialized Semi-Join
 *   WITH vip_cust AS (
 *     SELECT DISTINCT cust_id FROM orders
 *     WHERE order_day BETWEEN 200 AND 450 AND qty * unit_price >= 25000
 *   )
 *   SELECT c.tier, COUNT(*), SUM(c.balance_cents)
 *   FROM customers c WHERE c.cust_id IN vip_cust
 *   GROUP BY c.tier
 */
export function runQuery4IndexRangeSemiJoin(): void {
  vmResetProgram();

  emitOp(T.OP_OPEN_INDEX, 0, T.IDX_ORDERS_DAY);
  emitOp(T.OP_OPEN_READ, 1, T.TBL_ORDERS);
  emitOp(T.OP_OPEN_EPHEMERAL, 2);
  emitOp(T.OP_OPEN_READ, 3, T.TBL_CUSTOMERS);
  emitOp(T.OP_HASH_AGG_OPEN, 4);

  emitOp(T.OP_INTEGER, 40, 0, 0, 200);   // loDay
  emitOp(T.OP_INTEGER, 41, 0, 0, 450);   // hiDay
  emitOp(T.OP_INTEGER, 42, 0, 0, 25000); // high-value threshold

  // Stage 1: Index range scan on IDX_ORDERS_DAY -> materialize VIP customer IDs
  const emptyIdx = emitOp(T.OP_SEEK_GE, 0, 0, 40);
  const idxLoop = progLen;
  emitOp(T.OP_IDX_KEY, 0, 1); // r1 = order_day
  const pastHi = emitOp(T.OP_GT, 1, 0, 41);

  emitOp(T.OP_IDX_ROWID, 0, 2);
  emitOp(T.OP_SEEK_ROWID, 1, pastHi, 2);
  emitOp(T.OP_COLUMN, 1, 3, 3); // qty
  emitOp(T.OP_COLUMN, 1, 4, 4); // unit_price
  emitOp(T.OP_MUL, 3, 4, 5);    // amount
  const belowThresh = emitOp(T.OP_LT, 5, 0, 42);

  emitOp(T.OP_COLUMN, 1, 1, 6); // cust_id
  emitOp(T.OP_INSERT_EPH, 2, 6, 5);

  const nextIdx = progLen;
  patchP2(belowThresh, nextIdx);
  emitOp(T.OP_NEXT, 0, idxLoop);

  // Stage 2: Scan CUSTOMERS and semi-join against ephemeral VIP table
  const stage2 = progLen;
  patchP2(emptyIdx, stage2);
  patchP2(pastHi, stage2);
  const emptyCust = emitOp(T.OP_REWIND, 3, 0);

  const custLoop = progLen;
  emitOp(T.OP_COLUMN, 3, 0, 10); // cust_id
  const notVip = emitOp(T.OP_EPH_EXISTS, 2, 0, 10);

  emitOp(T.OP_COLUMN, 3, 2, 20); // tier (group key)
  emitOp(T.OP_COLUMN, 3, 4, 21); // balance_cents
  emitOp(T.OP_COLUMN, 3, 3, 22); // credit_score
  emitOp(T.OP_COPY, 21, 23);     // f64 min/max balance
  emitOp(T.OP_HASH_AGG_STEP, 4, 20);

  const nextCust = progLen;
  patchP2(notVip, nextCust);
  emitOp(T.OP_NEXT, 3, custLoop);

  // Stage 3: Emit per-tier aggregates
  const stage3 = progLen;
  patchP2(emptyCust, stage3);
  const emptyAgg = emitOp(T.OP_HASH_AGG_REWIND, 4, 0);
  const emitLoop = progLen;
  emitOp(T.OP_HASH_AGG_DATA, 4, 20);
  emitOp(T.OP_RESULT_ROW, 20, 6);
  emitOp(T.OP_HASH_AGG_NEXT, 4, emitLoop);

  const haltPc = progLen;
  patchP2(emptyAgg, haltPc);
  emitOp(T.OP_HALT);

  vmExecute();
}

/**
 * Q5: Category Profit Rollup + Reverse Cursor Scan (OP_LAST + OP_PREV)
 *   SELECT p.category_id, COUNT(*), SUM((o.unit_price - p.cost_cents) * o.qty)
 *   FROM orders o JOIN products p ON p.prod_id = o.prod_id
 *   GROUP BY p.category_id
 *   ORDER BY profit ASC (scanned in reverse via OP_PREV!)
 */
export function runQuery5ProfitReverseScan(): void {
  vmResetProgram();

  emitOp(T.OP_OPEN_READ, 0, T.TBL_ORDERS);
  emitOp(T.OP_OPEN_READ, 1, T.TBL_PRODUCTS);
  emitOp(T.OP_HASH_AGG_OPEN, 2);
  emitOp(T.OP_SORTER_OPEN, 3, 1); // ASC so OP_LAST + OP_PREV walks DESC!

  const emptyOrd = emitOp(T.OP_REWIND, 0, 0);
  const ordLoop = progLen;
  emitOp(T.OP_COLUMN, 0, 2, 1); // prod_id
  const badProd = emitOp(T.OP_SEEK_ROWID, 1, 0, 1);
  emitOp(T.OP_COLUMN, 1, 1, 20); // category_id (group)
  emitOp(T.OP_COLUMN, 1, 2, 2);  // cost_cents
  emitOp(T.OP_COLUMN, 0, 4, 3);  // unit_price
  emitOp(T.OP_COLUMN, 0, 3, 4);  // qty

  emitOp(T.OP_SUB, 3, 2, 5);     // unit_profit
  emitOp(T.OP_MUL, 5, 4, 21);    // total_profit
  emitOp(T.OP_MUL, 3, 4, 22);    // gross_rev
  emitOp(T.OP_COPY, 21, 23);     // profit metric for relaxed-SIMD min/max
  emitOp(T.OP_HASH_AGG_STEP, 2, 20);

  const nextOrd = progLen;
  patchP2(badProd, nextOrd);
  emitOp(T.OP_NEXT, 0, ordLoop);

  const aggStage = progLen;
  patchP2(emptyOrd, aggStage);
  const emptyAgg = emitOp(T.OP_HASH_AGG_REWIND, 2, 0);
  const aggLoop = progLen;
  emitOp(T.OP_HASH_AGG_DATA, 2, 20);
  emitOp(T.OP_COPY, 22, 30); // k1 = total_profit
  emitOp(T.OP_COPY, 20, 31); // k2 = category_id
  emitOp(T.OP_COPY, 21, 32); // v1 = count
  emitOp(T.OP_COPY, 23, 33); // v2 = gross_rev
  emitOp(T.OP_SORTER_INSERT, 3, 30);
  emitOp(T.OP_HASH_AGG_NEXT, 2, aggLoop);

  const sortPc = progLen;
  patchP2(emptyAgg, sortPc);
  const emptySort = emitOp(T.OP_SORTER_SORT, 3, 0);

  // Reverse scan using OP_LAST + OP_PREV!
  const emptyRev = emitOp(T.OP_LAST, 3, 0);
  const revLoop = progLen;
  emitOp(T.OP_SORTER_DATA, 3, 30);
  emitOp(T.OP_RESULT_ROW, 30, 4);
  emitOp(T.OP_PREV, 3, revLoop);

  const haltPc = progLen;
  patchP2(emptySort, haltPc);
  patchP2(emptyRev, haltPc);
  emitOp(T.OP_HALT);

  vmExecute();
}
