import { abort } from "./abort";
import { CodeChunk } from "./bytecode";
import { effGcReset, effGetStat } from "./gc_bridge";
import { buildProgram } from "./programs";
import { EffectVM } from "./vm";

const gChunk = new CodeChunk();
const gVm = new EffectVM();

@inline
function mix(h: u32, v: u32): u32 {
  return (h ^ v) * 16777619;
}

export function benchmark(): u32 {
  let h: u32 = 2166136261;

  for (let round: i32 = 0; round < 6; round++) {
    for (let progId: i32 = 0; progId < 4; progId++) {
      effGcReset();
      gVm.reset();
      const seed = (round * 131 + progId * 37 + 19) | 0;
      buildProgram(progId, seed, gChunk);
      const res = gVm.run(gChunk);
      h = mix(h, <u32>res);
      h = mix(h, <u32>gVm.opsRun);
      h = mix(h, <u32>effGetStat(0));
      h = mix(h, <u32>effGetStat(1));
      h = mix(h, <u32>effGetStat(2));
      h = mix(h, <u32>effGetStat(3));
      h = mix(h, <u32>effGetStat(4));
      h = mix(h, <u32>effGetStat(5));
    }
  }

  return h;
}
