import {
  GRID_SIZE,
  resetVM,
  runVM,
  outputEquals,
  steps,
  gpOps,
  outLen,
  outGet,
  sp,
  stackGet,
  gridGet,
} from "./vm";
import {
  loadHelloWorldExact,
  loadFactorial,
  loadSelfModifyingSquares,
  loadToroidalAndEdgeProgram,
  loadCollatzSeq,
} from "./programs";

@inline
function fnv64(h: u64, v: u64): u64 {
  return (h ^ v) * 1099511628211;
}

function hashVMState(h: u64): u64 {
  let acc = fnv64(h, steps);
  acc = fnv64(acc, u64(gpOps));
  acc = fnv64(acc, u64(outLen));
  for (let i: i32 = 0; i < outLen; i++) {
    acc = fnv64(acc, u64(outGet(i)));
  }
  acc = fnv64(acc, u64(sp));
  for (let i: i32 = 0; i < sp; i++) {
    acc = fnv64(acc, u64(stackGet(i)));
  }
  for (let i: i32 = 0; i < GRID_SIZE; i++) {
    const c = gridGet(i);
    if (c != 32) {
      acc = fnv64(acc, (u64(i) << 8) | u64(c));
    }
  }
  return acc;
}

export function benchmark(): u64 {
  let h: u64 = 14695981039346656037;

  // 1. Hello World (2D arrow routing + stringmode + ASCII math)
  resetVM(0x11111111);
  loadHelloWorldExact();
  if (!runVM(10000)) return 0xdead0001;
  if (!outputEquals("Hello World!\n")) return 0xdead0002;
  h = hashVMState(h);

  // 2. Factorial via & input (7! = 5040, 10! = 3628800)
  resetVM(0x22222222);
  loadFactorial(7);
  if (!runVM(10000)) return 0xdead0003;
  if (!outputEquals("5040 ")) return 0xdead0004;
  h = hashVMState(h);

  resetVM(0x33333333);
  loadFactorial(10);
  if (!runVM(10000)) return 0xdead0005;
  if (!outputEquals("3628800 ")) return 0xdead0006;
  h = hashVMState(h);

  // 3. Self-modifying p/g playfield squares (sum_{i=1..15} i^2 = 1240)
  resetVM(0x44444444);
  loadSelfModifyingSquares();
  if (!runVM(50000)) return 0xdead0007;
  if (!outputEquals("1240 ")) return 0xdead0008;
  if (gpOps < 40) return 0xdead0009;
  h = hashVMState(h);

  // 4. Toroidal wrap, div-by-zero, trampoline, ~ input, and deterministic ? walk
  for (let r: u32 = 0; r < 8; r++) {
    resetVM(0x55555555 + r * 0x9e3779b9);
    loadToroidalAndEdgeProgram("GLORP!");
    if (!runVM(20000)) return 0xdead000a;
    if (outLen < 8) return 0xdead000b;
    h = hashVMState(h);
  }

  // 5. Collatz sequences for n = 2..45 (multi-round 2D loop)
  for (let n: i32 = 2; n <= 45; n++) {
    resetVM(0x66666666 + u32(n));
    loadCollatzSeq(n);
    if (!runVM(200000)) return 0xdead000c;
    if (outLen == 0) return 0xdead000d;
    h = hashVMState(h);
  }

  return h;
}
