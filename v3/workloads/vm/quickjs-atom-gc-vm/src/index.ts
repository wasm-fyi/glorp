import { abort } from "./abort";
import { atomCount, atomHits, atomLookups, resetAtoms } from "./atoms";
import {
  gcStatExns,
  gcStatObjs,
  gcStatResizes,
  gcStatTransitions,
  resetShapeEdges,
} from "./gc_bridge";
import { compileJsProgram, icCount, resetCompiler } from "./lexer_compiler";
import {
  PROG_BST_NODES,
  PROG_CLOSURES_ARRAY_SORT,
  PROG_EXCEPTIONS_UNWIND,
  PROG_SHAPES_IC,
} from "./programs";
import {
  callsExecuted,
  icHits,
  icMisses,
  nativeCallsExecuted,
  opsExecuted,
  resetVm,
  runFunction,
  vmRunTryBody,
} from "./vm";

// Exported for WasmGC/exceptions runtime callback in src/gc_rt.wat
export function vm_run_try_body(frameIdx: i32, endPc: i32, sp: i32): u64 {
  return vmRunTryBody(frameIdx, endPc, sp);
}

@inline
function mix(h: u32, v: u32): u32 {
  return (h ^ v) * 16777619;
}

function runJs(src: string): i32 {
  const fnId = compileJsProgram(src);
  return runFunction(fnId);
}

export function benchmark(): u32 {
  resetAtoms();
  resetShapeEdges();
  resetCompiler();
  resetVm();

  let h: u32 = 2166136261;

  h = mix(h, <u32>runJs(PROG_SHAPES_IC));
  h = mix(h, <u32>runJs(PROG_EXCEPTIONS_UNWIND));
  h = mix(h, <u32>runJs(PROG_CLOSURES_ARRAY_SORT));
  h = mix(h, <u32>runJs(PROG_BST_NODES));

  // Fold VM, atom table, inline cache, and WasmGC/exception stats
  h = mix(h, <u32>atomCount);
  h = mix(h, <u32>atomLookups);
  h = mix(h, <u32>atomHits);
  h = mix(h, <u32>icCount);
  h = mix(h, <u32>icHits);
  h = mix(h, <u32>icMisses);
  h = mix(h, <u32>opsExecuted);
  h = mix(h, <u32>callsExecuted);
  h = mix(h, <u32>nativeCallsExecuted);
  h = mix(h, <u32>gcStatTransitions());
  h = mix(h, <u32>gcStatResizes());
  h = mix(h, <u32>gcStatExns());
  h = mix(h, <u32>gcStatObjs());

  return h;
}
