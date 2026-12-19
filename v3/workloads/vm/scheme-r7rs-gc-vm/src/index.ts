import { abort } from "./abort";
import {
  fixnumVal,
  gcCycles,
  gcReclaimedTotal,
  resetHeap,
  totalCellAllocs,
} from "./heap";
import { readAllProgram } from "./reader";
import { compileProgram, resetCompiler } from "./compiler";
import {
  contsCaptured,
  contsInvoked,
  opsExecuted,
  promptsUnwound,
  registerPrimitives,
  resetVmStats,
  runChunk,
  tailCallsExecuted,
} from "./vm";
import {
  PROG_CALLCC_PROMPTS,
  PROG_HOF_SORT,
  PROG_SYMBOLIC_DERIV,
  PROG_TAIL_CPS,
  PROG_VEC_GC,
} from "./programs";

@inline
function mix(h: u32, v: u32): u32 {
  return (h ^ v) * 16777619;
}

function evalSchemeProgram(src: string): i32 {
  const astList = readAllProgram(src);
  const chunkId = compileProgram(astList);
  const resVal = runChunk(chunkId);
  return fixnumVal(resVal);
}

export function benchmark(): u32 {
  resetHeap();
  resetCompiler();
  resetVmStats();
  registerPrimitives();

  let h: u32 = 2166136261;

  h = mix(h, <u32>evalSchemeProgram(PROG_TAIL_CPS));
  h = mix(h, <u32>evalSchemeProgram(PROG_SYMBOLIC_DERIV));
  h = mix(h, <u32>evalSchemeProgram(PROG_HOF_SORT));
  h = mix(h, <u32>evalSchemeProgram(PROG_CALLCC_PROMPTS));
  h = mix(h, <u32>evalSchemeProgram(PROG_VEC_GC));

  // Fold VM & GC telemetry into checksum
  h = mix(h, <u32>opsExecuted);
  h = mix(h, <u32>tailCallsExecuted);
  h = mix(h, <u32>contsCaptured);
  h = mix(h, <u32>contsInvoked);
  h = mix(h, <u32>promptsUnwound);
  h = mix(h, <u32>totalCellAllocs);
  h = mix(h, <u32>gcCycles);
  h = mix(h, <u32>gcReclaimedTotal);

  return h;
}
