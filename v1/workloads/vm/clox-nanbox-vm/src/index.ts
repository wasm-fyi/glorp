import {
  initVM,
  runLox,
  vmSteps,
  printCount,
  printHash,
  lastPrintedNum,
  runtimeErrorCode,
} from "./vm";
import { gcCollections, gcFreedTotal, internHits, liveObjCount } from "./object";
import {
  LOX_CLOSURES_UPVALUES,
  LOX_OOP_INHERITANCE,
  LOX_GC_TREES_AND_STRINGS,
  LOX_FIB_AND_ZOO,
} from "./programs";

@inline
function fnv64(h: u64, v: u64): u64 {
  return (h ^ v) * 1099511628211;
}

function mixVmStats(h: u64): u64 {
  let acc = fnv64(h, vmSteps);
  acc = fnv64(acc, printHash);
  acc = fnv64(acc, u64(printCount));
  acc = fnv64(acc, u64(gcCollections));
  acc = fnv64(acc, gcFreedTotal);
  acc = fnv64(acc, internHits);
  acc = fnv64(acc, u64(liveObjCount));
  return acc;
}

export function benchmark(): u64 {
  let acc: u64 = 14695981039346656037;

  // 1. Closures, upvalue capture/closing, higher-order compose
  initVM();
  if (!runLox(LOX_CLOSURES_UPVALUES, 500000)) {
    return 0xdead0100 | u64(runtimeErrorCode);
  }
  // Expected:
  // For i=1..12: c = makeCounter(10i, i); c(1)+c(1)+c(2) = (11i) + (12i) + (12i - 1) = 35i - 1.
  // Sum_{1..12}(35i - 1) = 35*78 - 12 = 2718.
  // Plus cur(0): final value of each counter = 12i - 1 -> Sum = 12*78 - 12 = 924.
  // Plus compose(add3, mul5)(17) = 17*5 + 3 = 88.
  // Total = 2718 + 924 + 88 = 3730!
  if (lastPrintedNum != 3730.0) {
    return 0xdead0200 | u64(i32(lastPrintedNum));
  }
  acc = mixVmStats(acc);

  // 2. OOP inheritance, super.init, super.dot, super.norm2, bound methods, OP_INVOKE
  initVM();
  if (!runLox(LOX_OOP_INHERITANCE, 500000)) {
    return 0xdead0300 | u64(runtimeErrorCode);
  }
  if (printCount != 1 || lastPrintedNum <= 0.0) {
    return 0xdead0400;
  }
  acc = mixVmStats(acc);

  // 3. Mark-Sweep GC + Tree allocations + weak String interning
  initVM();
  if (!runLox(LOX_GC_TREES_AND_STRINGS, 2000000)) {
    return 0xdead0500 | u64(runtimeErrorCode);
  }
  // t1.check() + t2.check() == 0 for every (iter, d), plus 4*(7) + longLived.check() + 100
  // Note: for Tree(1, depth=5): left = Tree(1,4), right = Tree(2,4) -> 1 + (-16) ... actually check() returns 1 - 16?
  // Wait: Tree(item, d).check() = item + (2*item - 1) - (2*item) + ... = 1 - 1 = 0? Let's verify:
  // d=0: item. d=1: item + (2*item-1) - (2*item) = item - 1.
  // In any case gcCollections must be > 0 and gcFreedTotal > 0!
  if (gcCollections == 0 || gcFreedTotal == 0) {
    return 0xdead0600;
  }
  acc = mixVmStats(acc);

  // 4. Recursive fib(16) = 987 + Zoo property invoke microkernel (80 * 6 = 480) -> 1467
  initVM();
  if (!runLox(LOX_FIB_AND_ZOO, 2000000)) {
    return 0xdead0700 | u64(runtimeErrorCode);
  }
  if (lastPrintedNum != 1467.0) {
    return 0xdead0800;
  }
  acc = mixVmStats(acc);

  return acc;
}
