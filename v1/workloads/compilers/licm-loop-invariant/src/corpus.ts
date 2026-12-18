import {
  OP_CONST,
  OP_ADD,
  OP_SUB,
  OP_MUL,
  OP_XOR,
  OP_SHL,
  OP_CMP_LT,
  OP_DIV,
  OP_LOAD,
  OP_STORE,
  OP_PHI,
  OP_BR_COND,
  OP_JMP,
  OP_RET,
  resetProgram,
  addBlock,
  addEdge,
  emitInst,
  addPhiArg,
  getDst,
} from "./ir";

function splitmix(state: u64): u64 {
  const z0: u64 = state + 0x9e3779b97f4a7c15;
  let z: u64 = (z0 ^ (z0 >> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
  return z ^ (z >> 31);
}

export function buildLoopProgram(stages: i32, seed: u64): void {
  resetProgram();
  let rng: u64 = seed;

  const entry: i32 = addBlock();
  const c0: i32 = getDst(emitInst(entry, OP_CONST, -1, -1, 0, true));
  const c1: i32 = getDst(emitInst(entry, OP_CONST, -1, -1, 1, true));
  rng = splitmix(rng);
  const cA: i32 = getDst(emitInst(entry, OP_CONST, -1, -1, <i32>(rng & 0x3F) + 7, true));
  rng = splitmix(rng);
  const cB: i32 = getDst(emitInst(entry, OP_CONST, -1, -1, <i32>(rng & 0x3F) + 11, true));
  const cLim: i32 = getDst(emitInst(entry, OP_CONST, -1, -1, 32, true));

  let cur: i32 = entry;
  let carry: i32 = cA;

  for (let st: i32 = 0; st < stages; st++) {
    rng = splitmix(rng);
    const kind: i32 = <i32>(rng % 3);

    if (kind == 0) {
      // Nested 2-level loop: outer header -> inner header -> inner body -> outer latch -> exit
      const outHdr: i32 = addBlock();
      const inHdr: i32 = addBlock();
      const inBody: i32 = addBlock();
      const outLatch: i32 = addBlock();
      const after: i32 = addBlock();

      emitInst(cur, OP_JMP, -1, -1, outHdr, false);
      addEdge(cur, outHdr);

      const pOuterI: i32 = emitInst(outHdr, OP_PHI, -1, -1, 0, true);
      const outerI: i32 = getDst(pOuterI);
      addPhiArg(pOuterI, c0, cur);

      const cmpOut: i32 = getDst(emitInst(outHdr, OP_CMP_LT, outerI, cLim, 0, true));
      emitInst(outHdr, OP_BR_COND, cmpOut, -1, inHdr, false);
      addEdge(outHdr, inHdr);
      addEdge(outHdr, after);

      // Outer-invariant expression placed inside outer header
      const outInv: i32 = getDst(emitInst(outHdr, OP_MUL, cA, cB, 0, true));

      const pInJ: i32 = emitInst(inHdr, OP_PHI, -1, -1, 0, true);
      const inJ: i32 = getDst(pInJ);
      addPhiArg(pInJ, c0, outHdr);

      const pInMix: i32 = emitInst(inHdr, OP_PHI, -1, -1, 0, true);
      const inMix: i32 = getDst(pInMix);
      addPhiArg(pInMix, c0, outHdr);

      const cmpIn: i32 = getDst(emitInst(inHdr, OP_CMP_LT, inJ, cLim, 0, true));
      emitInst(inHdr, OP_BR_COND, cmpIn, -1, inBody, false);
      addEdge(inHdr, inBody);
      addEdge(inHdr, outLatch);

      // Inner body: pure invariants depending on outerI (inner-loop invariant!) and constants (both-loop invariant!)
      const invBoth1: i32 = getDst(emitInst(inBody, OP_ADD, cA, cB, 0, true));
      const invBoth2: i32 = getDst(emitInst(inBody, OP_XOR, invBoth1, outInv, 0, true));
      const invInner1: i32 = getDst(emitInst(inBody, OP_SHL, outerI, c1, 0, true));
      const invInner2: i32 = getDst(emitInst(inBody, OP_ADD, invInner1, invBoth2, 0, true));

      // Safe load when no store in inner loop
      const safeLd: i32 = getDst(emitInst(inBody, OP_LOAD, invBoth1, -1, st, true));
      const mix: i32 = getDst(emitInst(inBody, OP_ADD, inJ, invInner2, 0, true));
      const mix2: i32 = getDst(emitInst(inBody, OP_XOR, mix, safeLd, 0, true));
      const nextJ: i32 = getDst(emitInst(inBody, OP_ADD, inJ, c1, 0, true));

      addPhiArg(pInJ, nextJ, inBody);
      addPhiArg(pInMix, mix2, inBody);
      emitInst(inBody, OP_JMP, -1, -1, inHdr, false);
      addEdge(inBody, inHdr);

      // Outer latch: safe division dominating outer loop exit? No, outLatch does NOT dominate outHdr exit!
      const divSkip: i32 = getDst(emitInst(outLatch, OP_DIV, cB, cA, 0, true));
      const nextI: i32 = getDst(emitInst(outLatch, OP_ADD, outerI, c1, 0, true));
      emitInst(outLatch, OP_STORE, divSkip, inMix, st, false);
      addPhiArg(pOuterI, nextI, outLatch);
      emitInst(outLatch, OP_JMP, -1, -1, outHdr, false);
      addEdge(outLatch, outHdr);

      carry = outInv;
      cur = after;
    } else if (kind == 1) {
      // Single loop with store-blocked load + conditional block + safe pure invariant chain
      const hdr: i32 = addBlock();
      const b1: i32 = addBlock();
      const b2: i32 = addBlock();
      const latch: i32 = addBlock();
      const after: i32 = addBlock();

      emitInst(cur, OP_JMP, -1, -1, hdr, false);
      addEdge(cur, hdr);

      const pI: i32 = emitInst(hdr, OP_PHI, -1, -1, 0, true);
      const iv: i32 = getDst(pI);
      addPhiArg(pI, c0, cur);

      const cmp: i32 = getDst(emitInst(hdr, OP_CMP_LT, iv, cLim, 0, true));
      emitInst(hdr, OP_BR_COND, cmp, -1, b1, false);
      addEdge(hdr, b1);
      addEdge(hdr, after);

      // Header dominates exit `hdr`! So invariant OP_DIV in hdr IS safe to hoist if operands invariant
      const hdrInv: i32 = getDst(emitInst(hdr, OP_ADD, carry, cB, 0, true));
      const hdrDiv: i32 = getDst(emitInst(hdr, OP_DIV, hdrInv, cA, 0, true));

      const condB: i32 = getDst(emitInst(b1, OP_CMP_LT, iv, cA, 0, true));
      emitInst(b1, OP_BR_COND, condB, -1, b2, false);
      addEdge(b1, b2);
      addEdge(b1, latch);

      // Inside conditional block b2: unsafe div (must NOT hoist) + aliased load (blocked by store in latch) + pure chain (hoistable!)
      const pure1: i32 = getDst(emitInst(b2, OP_MUL, cA, hdrDiv, 0, true));
      const pure2: i32 = getDst(emitInst(b2, OP_SUB, pure1, cB, 0, true));
      const unsafeDiv: i32 = getDst(emitInst(b2, OP_DIV, pure2, cA, 0, true));
      const blockedLd: i32 = getDst(emitInst(b2, OP_LOAD, cA, -1, st, true));
      const b2Res: i32 = getDst(emitInst(b2, OP_XOR, unsafeDiv, blockedLd, 0, true));
      emitInst(b2, OP_JMP, -1, -1, latch, false);
      addEdge(b2, latch);

      const pLatch: i32 = emitInst(latch, OP_PHI, -1, -1, 0, true);
      const latchVal: i32 = getDst(pLatch);
      addPhiArg(pLatch, hdrDiv, b1);
      addPhiArg(pLatch, b2Res, b2);

      emitInst(latch, OP_STORE, latchVal, iv, st, false);
      const nextIv: i32 = getDst(emitInst(latch, OP_ADD, iv, c1, 0, true));
      addPhiArg(pI, nextIv, latch);
      emitInst(latch, OP_JMP, -1, -1, hdr, false);
      addEdge(latch, hdr);

      carry = hdrInv;
      cur = after;
    } else {
      // Multi-entry-preheader diamond leading into a pure loop
      const left: i32 = addBlock();
      const right: i32 = addBlock();
      const hdr: i32 = addBlock();
      const body: i32 = addBlock();
      const after: i32 = addBlock();

      const cmp0: i32 = getDst(emitInst(cur, OP_CMP_LT, carry, cB, 0, true));
      emitInst(cur, OP_BR_COND, cmp0, -1, left, false);
      addEdge(cur, left);
      addEdge(cur, right);

      const vL: i32 = getDst(emitInst(left, OP_ADD, carry, c1, 0, true));
      emitInst(left, OP_JMP, -1, -1, hdr, false);
      addEdge(left, hdr);

      const vR: i32 = getDst(emitInst(right, OP_SUB, carry, c1, 0, true));
      emitInst(right, OP_JMP, -1, -1, hdr, false);
      addEdge(right, hdr);

      const pVal: i32 = emitInst(hdr, OP_PHI, -1, -1, 0, true);
      const pv: i32 = getDst(pVal);
      addPhiArg(pVal, vL, left);
      addPhiArg(pVal, vR, right);

      const cmpH: i32 = getDst(emitInst(hdr, OP_CMP_LT, pv, cLim, 0, true));
      emitInst(hdr, OP_BR_COND, cmpH, -1, body, false);
      addEdge(hdr, body);
      addEdge(hdr, after);

      // Pure loop body with invariant chain + inductive step
      const inv1: i32 = getDst(emitInst(body, OP_MUL, cA, cB, 0, true));
      const inv2: i32 = getDst(emitInst(body, OP_SHL, inv1, c1, 0, true));
      const ldPure: i32 = getDst(emitInst(body, OP_LOAD, inv2, -1, st, true));
      const nextPv: i32 = getDst(emitInst(body, OP_ADD, pv, ldPure, 0, true));
      addPhiArg(pVal, nextPv, body);
      emitInst(body, OP_JMP, -1, -1, hdr, false);
      addEdge(body, hdr);

      carry = pv;
      cur = after;
    }
  }

  emitInst(cur, OP_RET, carry, -1, 0, false);
}
