import { buildCorpusCase } from "./corpus";
import { evalConcrete, setRuntimeArg } from "./ir";
import {
  deadBlocksPruned,
  foldedBranches,
  foldedConstants,
  resetOptStats,
  runComptimeFold,
} from "./lattice";

@inline
function fnv64(h: u64, v: u64): u64 {
  return (h ^ v) * 1099511628211;
}

export function benchmark(): u64 {
  resetOptStats();
  let h: u64 = 14695981039346656037;

  for (let round: i32 = 0; round < 16; round++) {
    const seed: i64 = <i64>(round * 13 + 7);
    const a0: i64 = <i64>(round * 37 - 110);
    const a1: i64 = <i64>(round * 19 + 45);

    buildCorpusCase(round, seed);
    setRuntimeArg(0, a0);
    setRuntimeArg(1, a1);
    const preVal = evalConcrete();

    const latHash = runComptimeFold();
    const postVal = evalConcrete();
    if (preVal != postVal) {
      return 0xDEAD0001 + <u64>round;
    }

    h = fnv64(h, <u64>postVal);
    h = fnv64(h, latHash);
  }

  h = fnv64(h, <u64>foldedConstants);
  h = fnv64(h, <u64>foldedBranches);
  h = fnv64(h, <u64>deadBlocksPruned);
  return h;
}
