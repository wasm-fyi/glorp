import { abort } from "./abort";
import { allocI32Array, resetArena } from "./heap";
import { StgExpr } from "./stg_ast";
import { StgCompiler } from "./stg_compile";
import {
  buildBlackholeCycle,
  buildInfiniteFibs,
  buildLazySievePrimes,
  buildLazyTreePrune,
  buildPapPipeline,
  buildSharedCallByNeed,
} from "./programs";

@external("stg_rt", "stg_gc_eval")
declare function stg_gc_eval(progPtr: usize, statsPtr: usize): i32;

@inline
function mix(h: u64, v: u64): u64 {
  h ^= v;
  h *= 0x100000001b3;
  return h;
}

function runStg(expr: StgExpr, statsPtr: usize): i32 {
  const compiler = new StgCompiler();
  const progPtr = compiler.compile(expr);
  return stg_gc_eval(progPtr, statsPtr);
}

export function benchmark(): u64 {
  resetArena();
  const statsPtr = allocI32Array(12);
  for (let i = 0; i < 12; i++) {
    store<i32>(statsPtr + (<usize>i * 4), 0);
  }

  let h: u64 = 0xcbf29ce484222325;

  const r1 = runStg(buildSharedCallByNeed(), statsPtr);
  const r2 = runStg(buildBlackholeCycle(), statsPtr);
  const r3 = runStg(buildInfiniteFibs(), statsPtr);
  const r4 = runStg(buildLazySievePrimes(), statsPtr);
  const r5 = runStg(buildPapPipeline(), statsPtr);
  const r6 = runStg(buildLazyTreePrune(), statsPtr);

  h = mix(h, <u64>(<u32>r1));
  h = mix(h, <u64>(<u32>r2));
  h = mix(h, <u64>(<u32>r3));
  h = mix(h, <u64>(<u32>r4));
  h = mix(h, <u64>(<u32>r5));
  h = mix(h, <u64>(<u32>r6));

  // Fold WasmGC STG execution telemetry (thunks, blackholes, updates, indirections, cycles, PAPs)
  for (let i = 0; i < 10; i++) {
    const val = load<u32>(statsPtr + (<usize>i * 4));
    h = mix(h, <u64>val);
  }

  // Reference abort symbol so --use abort=src/abort/abort links cleanly
  if (h == 0) {
    abort(0, 0, 0, 0);
  }
  return h;
}
