import "./abort";
import {
  buildRequestContext,
  compilePolicyComprehension,
  compilePolicyRbac,
  compilePolicyScore,
} from "./policies";
import { resetArenas } from "./types";
import { resetVmCounters, runCelProgram, totalStepsExecuted } from "./vm";

@inline
function mix64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 0x100000001b3;
  h ^= h >>> 33;
  h *= 0xff51afd7ed558ccd;
  h ^= h >>> 33;
  return h;
}

export function benchmark(): u64 {
  resetArenas();
  resetVmCounters();

  let pRbac = compilePolicyRbac();
  let pComp = compilePolicyComprehension();
  let pScore = compilePolicyScore();

  let hash: u64 = 14695981039346656037;

  // Known-answer checks on deterministic requests
  const reqCheck = buildRequestContext(2);
  hash = mix64(hash, u64(runCelProgram(pRbac, reqCheck)));
  hash = mix64(hash, u64(runCelProgram(pComp, reqCheck)));

  // Batch evaluate 64 requests across all 3 compiled policies (resetting transient arenas every 16 reqs)
  for (let i: i32 = 0; i < 64; i++) {
    if ((i & 15) == 0) {
      resetArenas();
      pRbac = compilePolicyRbac();
      pComp = compilePolicyComprehension();
      pScore = compilePolicyScore();
    }
    const req = buildRequestContext(i);
    hash = mix64(hash, u64(runCelProgram(pRbac, req)));
    hash = mix64(hash, u64(runCelProgram(pComp, req)));
    hash = mix64(hash, u64(runCelProgram(pScore, req)));
  }

  hash = mix64(hash, totalStepsExecuted);
  return hash;
}
