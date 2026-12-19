import { abort } from "./abort";
import { resetClassMeta } from "./classmeta";
import { gcCycles, gcReclaimedTotal, resetHeap, totalAllocs } from "./heap";
import {
  executeMethod,
  resetInterpreterStats,
  totalExceptionsCaught,
  totalInterfaceCalls,
  totalOpsExecuted,
  totalVirtualCalls,
} from "./interp";
import {
  M_BENCH_BST_GC,
  M_BENCH_DFA_SWITCH,
  M_BENCH_EXPR_EXC,
  M_BENCH_QSORT,
  M_BENCH_SHAPES,
  registerClassesAndPrograms,
} from "./programs";

@inline
function mix(h: u32, v: u32): u32 {
  return (h ^ v) * 16777619;
}

export function benchmark(): u32 {
  resetClassMeta();
  resetHeap();
  resetInterpreterStats();
  registerClassesAndPrograms();

  let h: u32 = 2166136261;

  // 1. Polymorphic Shape hierarchy + Computable interface + checkcast/CCE
  const r1 = executeMethod(M_BENCH_SHAPES, 128, 0);
  h = mix(h, <u32>r1);

  // 2. Recursive Quicksort on 320-element int[] + ArrayIndexOutOfBoundsException catch
  const r2 = executeMethod(M_BENCH_QSORT, 320, 0);
  h = mix(h, <u32>r2);

  // 3. Expression AST evaluator + deep multi-frame ArithmeticException unwinding
  const r3 = executeMethod(M_BENCH_EXPR_EXC, 64, 0);
  h = mix(h, <u32>r3);

  // 4. Binary Search Tree + Comparable.compareTo interface + 6 epochs of mark-sweep GC
  const r4 = executeMethod(M_BENCH_BST_GC, 6, 80);
  h = mix(h, <u32>r4);

  // 5. TABLESWITCH byte-stream DFA processor
  const r5 = executeMethod(M_BENCH_DFA_SWITCH, 4096, 0);
  h = mix(h, <u32>r5);

  // Fold exact VM & GC telemetry into final checksum
  h = mix(h, <u32>totalOpsExecuted);
  h = mix(h, <u32>totalExceptionsCaught);
  h = mix(h, <u32>totalVirtualCalls);
  h = mix(h, <u32>totalInterfaceCalls);
  h = mix(h, <u32>totalAllocs);
  h = mix(h, <u32>gcCycles);
  h = mix(h, <u32>gcReclaimedTotal);

  return h;
}
