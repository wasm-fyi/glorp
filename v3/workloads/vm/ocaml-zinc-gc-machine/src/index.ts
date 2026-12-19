import { abort } from "./abort";
import { buildAstProgram } from "./ast";
import { buildZincProgram } from "./programs";
import { ZincChunk, zincGetStat, zincRun } from "./zinc_bridge";

const gChunk = new ZincChunk();

@inline
function mix(h: u32, v: u32): u32 {
  return (h ^ v) * 16777619;
}

export function benchmark(): u32 {
  let h: u32 = 2166136261;

  for (let round: i32 = 0; round < 14; round++) {
    for (let pid: i32 = 0; pid < 5; pid++) {
      const seed = (round * 131 + pid * 43 + 7) | 0;
      if (pid == 4) {
        buildAstProgram(seed, gChunk);
      } else {
        buildZincProgram(pid, seed, gChunk);
      }
      const res = zincRun(gChunk.ptr(), gChunk.len);
      h = mix(h, <u32>res);
      h = mix(h, <u32>zincGetStat(0));
      h = mix(h, <u32>zincGetStat(1));
      h = mix(h, <u32>zincGetStat(2));
      h = mix(h, <u32>zincGetStat(3));
      h = mix(h, <u32>zincGetStat(4));
      h = mix(h, <u32>zincGetStat(5));
      h = mix(h, <u32>zincGetStat(6));
    }
  }

  return h;
}
