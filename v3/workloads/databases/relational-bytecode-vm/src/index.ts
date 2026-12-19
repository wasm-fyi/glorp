import "./abort";
import { storageResetAndPopulate } from "./storage";
import {
  vmResetAll,
  vmResultHash,
  vmResultRows,
  vmInstructionsExecuted,
} from "./vm";
import {
  runQuery1SimdAggSort,
  runQuery2IndexedJoin,
  runQuery3ThreeWaySimdTopK,
  runQuery4IndexRangeSemiJoin,
  runQuery5ProfitReverseScan,
} from "./queries";

/**
 * Pure, idempotent SQLite-VDBE-style Register-Based Relational Bytecode VM benchmark.
 * Populates a 3-table relational database with sorted secondary indexes and executes
 * 5 compiled SQL query plans (vectorized filters, indexed nested-loop joins, 3-way
 * feature-scored top-K ranking, ephemeral semi-join materialization, and reverse scans).
 */
export function benchmark(): u64 {
  vmResetAll();
  storageResetAndPopulate();

  runQuery1SimdAggSort();
  runQuery2IndexedJoin();
  runQuery3ThreeWaySimdTopK();
  runQuery4IndexRangeSemiJoin();
  runQuery5ProfitReverseScan();

  let h = vmResultHash;
  h = (h ^ vmResultRows) * 0x100000001b3;
  h = (h ^ vmInstructionsExecuted) * 0x100000001b3;
  return h;
}
