import { abort } from "./abort";
import {
  compileSchedule,
  gc_pred_eval_timestamp,
  gc_pred_reset,
} from "./calendar";

@inline
function mix(h: u32, v: u32): u32 {
  return (h ^ v) * 16777619;
}

export function benchmark(): u32 {
  // Prevent dead-code stripping of abort symbol
  if (false) abort(0, 0, 0, 0);

  const exprs: StaticArray<string> = [
    "*-*-* 00:00:00",
    "Mon..Fri *-*-01..15/2 09..17:00,30:00",
    "Sat,Sun *-02-29 12:00:00",
    "*-01,06,12~01 23:59:00",
    "2024..2028/2-03,09-15 04:15:00",
    "0,30 8-18 * * 1-5",
    "*/15 0-6,20-23 1,15 * *",
    "15 14 1 * *",
    "@daily",
    "@weekly",
    "@monthly",
    "quarterly",
    "semiannually",
    "hourly",
    "Wed *-*-* 00..23/4:00:00",
    "*-02~01 18:00:00",
  ];

  const n = exprs.length;
  gc_pred_reset(n);

  const schedIds = new StaticArray<i32>(n);
  for (let i = 0; i < n; i++) {
    schedIds[i] = compileSchedule(exprs[i]);
  }

  let h: u32 = 2166136261;

  // Sweep 2,400 deterministic timestamps spanning 2024-01-01 .. 2028-12-31
  // (covering leap day 2024-02-29 & 2028-02-29, month-ends, and quarter boundaries)
  const baseTs: i64 = 1704067200; // 2024-01-01 00:00:00 UTC
  const stepSec: i64 = 1800 * 37 + 900; // hits :00, :15, :30, :45 and various hours/days

  for (let k: i32 = 0; k < 2400; k++) {
    const ts: i64 = baseTs + <i64>k * stepSec;
    let mask: u32 = 0;
    for (let s = 0; s < n; s++) {
      if (gc_pred_eval_timestamp(schedIds[s], ts) != 0) {
        mask |= (<u32>1) << (<u32>s);
      }
    }
    h = mix(h, mask);
  }

  // Also test exact known boundary timestamps (Feb 29 leap day, Dec 31 month-end, Monday midnight)
  const boundaryTs: StaticArray<i64> = [
    1709208000, // 2024-02-29 12:00:00 UTC (Thu)
    1709229600, // 2024-02-29 18:00:00 UTC (Thu, last day of Feb!)
    1735689540, // 2024-12-31 23:59:00 UTC (Tue, last day of Dec!)
    1711929600, // 2024-04-01 00:00:00 UTC (Mon, quarterly + weekly + monthly + daily!)
    1740873600, // 2025-03-02 00:00:00 UTC (Sun)
    1835352000, // 2028-02-29 12:00:00 UTC (Tue)
    1718496000, // 2024-06-16 00:00:00 UTC (Sun)
    1710476100, // 2024-03-15 04:15:00 UTC (Fri)
  ];

  for (let b = 0; b < boundaryTs.length; b++) {
    let bmask: u32 = 0;
    for (let s = 0; s < n; s++) {
      if (gc_pred_eval_timestamp(schedIds[s], boundaryTs[b]) != 0) {
        bmask |= (<u32>1) << (<u32>s);
      }
    }
    h = mix(h, bmask);
  }

  return h;
}
