import "./abort";
import {
  METER_MODE_CALL,
  METER_MODE_INLINE_GLOBAL,
  executeWasmBody,
  fnv64,
  inBodyBuf,
  outBodyBuf,
  rewriteFunctionBody,
  rewriteStatsPtr,
} from "./gas_rewriter";
import {
  OP_BLOCK,
  OP_BR,
  OP_BR_IF,
  OP_BR_TABLE,
  OP_ELSE,
  OP_END,
  OP_I32_ADD,
  OP_I32_AND,
  OP_I32_CONST,
  OP_I32_EQZ,
  OP_I32_GE_S,
  OP_I32_GT_S,
  OP_I32_LOAD,
  OP_I32_LT_S,
  OP_I32_MUL,
  OP_I32_ROTL,
  OP_I32_STORE,
  OP_I32_SUB,
  OP_I32_XOR,
  OP_IF,
  OP_LOCAL_GET,
  OP_LOCAL_SET,
  OP_LOCAL_TEE,
  OP_LOOP,
  writeLebS32,
  writeLebU32,
} from "./opcodes";

let rngState: u64 = 0x9e3779b97f4a7c15;

@inline
function nextRand(): u64 {
  rngState += 0x9e3779b97f4a7c15;
  let z = rngState;
  z = (z ^ (z >>> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >>> 27)) * 0x94d049bb133111eb;
  return z ^ (z >>> 31);
}

class BodyEmitter {
  pos: i32 = 0;

  reset(localDecls: i32, localCount: u32): void {
    this.pos = 0;
    this.pos = writeLebU32(inBodyBuf, this.pos, <u32>localDecls);
    if (localDecls > 0) {
      this.pos = writeLebU32(inBodyBuf, this.pos, localCount);
      store<u8>(inBodyBuf + <usize>this.pos, 0x7f); // i32
      this.pos++;
    }
  }

  op(code: u8): void {
    store<u8>(inBodyBuf + <usize>this.pos, code);
    this.pos++;
  }

  u32imm(v: u32): void {
    this.pos = writeLebU32(inBodyBuf, this.pos, v);
  }

  s32imm(v: i32): void {
    this.pos = writeLebS32(inBodyBuf, this.pos, v);
  }

  blockVoid(code: u8): void {
    this.op(code);
    this.op(0x40);
  }

  i32Const(v: i32): void {
    this.op(OP_I32_CONST);
    this.s32imm(v);
  }

  localOp(code: u8, idx: u32): void {
    this.op(code);
    this.u32imm(idx);
  }

  memOp(code: u8, align: u32, offset: u32): void {
    this.op(code);
    this.u32imm(align);
    this.u32imm(offset);
  }
}

const emitter = new BodyEmitter();

// Synthesize an iterative Fibonacci + checksum loop Wasm body
function buildFibLoopBody(): i32 {
  // params: 0 = n, 1 = seed; locals 2 = a, 3 = b, 4 = i, 5 = tmp
  emitter.reset(1, 4);
  emitter.i32Const(0);
  emitter.localOp(OP_LOCAL_SET, 2);
  emitter.i32Const(1);
  emitter.localOp(OP_LOCAL_SET, 3);
  emitter.i32Const(0);
  emitter.localOp(OP_LOCAL_SET, 4);

  emitter.blockVoid(OP_BLOCK);
  emitter.blockVoid(OP_LOOP);
  emitter.localOp(OP_LOCAL_GET, 4);
  emitter.localOp(OP_LOCAL_GET, 0);
  emitter.op(OP_I32_GE_S);
  emitter.op(OP_BR_IF);
  emitter.u32imm(1);

  emitter.localOp(OP_LOCAL_GET, 2);
  emitter.localOp(OP_LOCAL_GET, 3);
  emitter.op(OP_I32_ADD);
  emitter.localOp(OP_LOCAL_SET, 5);

  emitter.localOp(OP_LOCAL_GET, 3);
  emitter.localOp(OP_LOCAL_SET, 2);
  emitter.localOp(OP_LOCAL_GET, 5);
  emitter.localOp(OP_LOCAL_SET, 3);

  emitter.localOp(OP_LOCAL_GET, 4);
  emitter.i32Const(1);
  emitter.op(OP_I32_ADD);
  emitter.localOp(OP_LOCAL_SET, 4);

  emitter.op(OP_BR);
  emitter.u32imm(0);
  emitter.op(OP_END); // end loop
  emitter.op(OP_END); // end block

  emitter.localOp(OP_LOCAL_GET, 2);
  emitter.localOp(OP_LOCAL_GET, 1);
  emitter.op(OP_I32_XOR);
  emitter.op(OP_END); // end func
  return emitter.pos;
}

// Synthesize a br_table + if/else + memory load/store dispatcher function body
function buildBrTableContractBody(rounds: i32): i32 {
  // params: 0 = opSelect, 1 = initVal; locals: 2 = acc, 3 = idx
  emitter.reset(1, 2);
  emitter.localOp(OP_LOCAL_GET, 1);
  emitter.localOp(OP_LOCAL_SET, 2);
  emitter.i32Const(0);
  emitter.localOp(OP_LOCAL_SET, 3);

  emitter.blockVoid(OP_BLOCK);
  emitter.blockVoid(OP_LOOP);
  emitter.localOp(OP_LOCAL_GET, 3);
  emitter.i32Const(rounds);
  emitter.op(OP_I32_GE_S);
  emitter.op(OP_BR_IF);
  emitter.u32imm(1);

  // Nested 4-way br_table dispatch (1 outer exit block + 4 case blocks)
  emitter.blockVoid(OP_BLOCK);
  emitter.blockVoid(OP_BLOCK);
  emitter.blockVoid(OP_BLOCK);
  emitter.blockVoid(OP_BLOCK);
  emitter.blockVoid(OP_BLOCK);
  emitter.localOp(OP_LOCAL_GET, 0);
  emitter.localOp(OP_LOCAL_GET, 3);
  emitter.op(OP_I32_ADD);
  emitter.i32Const(3);
  emitter.op(OP_I32_AND);
  emitter.op(OP_BR_TABLE);
  emitter.u32imm(3);
  emitter.u32imm(0);
  emitter.u32imm(1);
  emitter.u32imm(2);
  emitter.u32imm(3);
  emitter.op(OP_END); // case 0
  emitter.localOp(OP_LOCAL_GET, 2);
  emitter.i32Const(17);
  emitter.op(OP_I32_MUL);
  emitter.i32Const(5);
  emitter.op(OP_I32_ADD);
  emitter.localOp(OP_LOCAL_SET, 2);
  emitter.op(OP_BR);
  emitter.u32imm(3);
  emitter.op(OP_END); // case 1
  emitter.localOp(OP_LOCAL_GET, 2);
  emitter.i32Const(7);
  emitter.op(OP_I32_ROTL);
  emitter.i32Const(0x9e37);
  emitter.op(OP_I32_XOR);
  emitter.localOp(OP_LOCAL_SET, 2);
  emitter.op(OP_BR);
  emitter.u32imm(2);
  emitter.op(OP_END); // case 2
  emitter.i32Const(64);
  emitter.localOp(OP_LOCAL_GET, 2);
  emitter.memOp(OP_I32_STORE, 2, 0);
  emitter.i32Const(64);
  emitter.memOp(OP_I32_LOAD, 2, 0);
  emitter.i32Const(13);
  emitter.op(OP_I32_SUB);
  emitter.localOp(OP_LOCAL_SET, 2);
  emitter.op(OP_BR);
  emitter.u32imm(1);
  emitter.op(OP_END); // case 3 / default
  emitter.localOp(OP_LOCAL_GET, 2);
  emitter.i32Const(1);
  emitter.op(OP_I32_AND);
  emitter.blockVoid(OP_IF);
  emitter.localOp(OP_LOCAL_GET, 2);
  emitter.i32Const(31);
  emitter.op(OP_I32_ADD);
  emitter.localOp(OP_LOCAL_SET, 2);
  emitter.op(OP_ELSE);
  emitter.localOp(OP_LOCAL_GET, 2);
  emitter.i32Const(19);
  emitter.op(OP_I32_XOR);
  emitter.localOp(OP_LOCAL_SET, 2);
  emitter.op(OP_END);
  emitter.op(OP_END); // end outer dispatch block

  emitter.localOp(OP_LOCAL_GET, 3);
  emitter.i32Const(1);
  emitter.op(OP_I32_ADD);
  emitter.localOp(OP_LOCAL_SET, 3);
  emitter.op(OP_BR);
  emitter.u32imm(0);
  emitter.op(OP_END); // end loop
  emitter.op(OP_END); // end outer block

  emitter.localOp(OP_LOCAL_GET, 2);
  emitter.op(OP_END);
  return emitter.pos;
}

function verifyGoldenMetering(): u64 {
  let h: u64 = 0xcbf29ce484222325;

  // 1. Rewrite Fibonacci loop with call-based gas metering
  const fibLen = buildFibLoopBody();
  const rawRes = executeWasmBody(inBodyBuf, fibLen, 10, 0x55, 100000, 0);
  if (load<u32>(rewriteStatsPtr + 24) != 0 || rawRes != (55 ^ 0x55)) return 0;

  const outLen = rewriteFunctionBody(fibLen, METER_MODE_CALL, 0);
  if (outLen <= fibLen) return 0;

  const instrCount = load<u32>(rewriteStatsPtr);
  const blockCount = load<u32>(rewriteStatsPtr + 4);
  const injected = load<u32>(rewriteStatsPtr + 8);
  if (blockCount < 4 || injected < 3) return 0;

  // Execute rewritten body with generous budget -> exact functional equivalence + gas measurement
  const budget: i64 = 100000;
  const meteredRes = executeWasmBody(outBodyBuf, outLen, 10, 0x55, budget, 0);
  if (load<u32>(rewriteStatsPtr + 24) != 0 || meteredRes != rawRes) return 0;
  const gasUsed = budget - load<i64>(rewriteStatsPtr + 32);
  if (gasUsed <= 0) return 0;

  // Exact boundary check: budget == gasUsed succeeds, budget == gasUsed - 1 traps with OOG (status=1)!
  const exactRes = executeWasmBody(outBodyBuf, outLen, 10, 0x55, gasUsed, 0);
  if (load<u32>(rewriteStatsPtr + 24) != 0 || exactRes != rawRes) return 0;
  executeWasmBody(outBodyBuf, outLen, 10, 0x55, gasUsed - 1, 0);
  if (load<u32>(rewriteStatsPtr + 24) != 1) return 0;

  h = fnv64(h, <u64>instrCount);
  h = fnv64(h, <u64>blockCount);
  h = fnv64(h, <u64>gasUsed);

  // 2. Rewrite same body in inline-global mode & verify identical gas consumption!
  const inlineLen = rewriteFunctionBody(fibLen, METER_MODE_INLINE_GLOBAL, 0);
  if (inlineLen <= outLen) return 0;
  const inlineRes = executeWasmBody(outBodyBuf, inlineLen, 10, 0x55, budget, 0);
  if (load<u32>(rewriteStatsPtr + 24) != 0 || inlineRes != rawRes) return 0;
  const inlineGasUsed = budget - load<i64>(rewriteStatsPtr + 32);
  if (inlineGasUsed != gasUsed) return 0;

  h = fnv64(h, <u64>inlineLen);
  return h;
}

// Synthesizes diverse randomized Wasm MVP control-flow bodies (if/else, nested loops, br_table, memops)
function buildRandomizedBody(seed: u64, nBlocks: i32): i32 {
  emitter.reset(1, 3);
  emitter.localOp(OP_LOCAL_GET, 0);
  emitter.localOp(OP_LOCAL_SET, 2); // acc
  emitter.i32Const(0);
  emitter.localOp(OP_LOCAL_SET, 3); // idx
  emitter.i32Const(0);
  emitter.localOp(OP_LOCAL_SET, 4); // tmp

  emitter.blockVoid(OP_BLOCK);
  emitter.blockVoid(OP_LOOP);
  emitter.localOp(OP_LOCAL_GET, 3);
  emitter.localOp(OP_LOCAL_GET, 1);
  emitter.op(OP_I32_GE_S);
  emitter.op(OP_BR_IF);
  emitter.u32imm(1);

  for (let k: i32 = 0; k < nBlocks; k++) {
    const kind = <u32>((seed >> ((k * 3) & 31)) & 3);
    if (kind == 0) {
      emitter.localOp(OP_LOCAL_GET, 2);
      emitter.i32Const(1);
      emitter.op(OP_I32_AND);
      emitter.blockVoid(OP_IF);
      emitter.localOp(OP_LOCAL_GET, 2);
      emitter.i32Const(<i32>((k + 3) * 17));
      emitter.op(OP_I32_ADD);
      emitter.localOp(OP_LOCAL_SET, 2);
      emitter.op(OP_ELSE);
      emitter.localOp(OP_LOCAL_GET, 2);
      emitter.i32Const(<i32>((k + 5) * 29));
      emitter.op(OP_I32_XOR);
      emitter.localOp(OP_LOCAL_SET, 2);
      emitter.op(OP_END);
    } else if (kind == 1) {
      emitter.i32Const(128 + ((k * 4) & 252));
      emitter.localOp(OP_LOCAL_GET, 2);
      emitter.memOp(OP_I32_STORE, 2, 0);
      emitter.i32Const(128 + ((k * 4) & 252));
      emitter.memOp(OP_I32_LOAD, 2, 0);
      emitter.i32Const(3);
      emitter.op(OP_I32_MUL);
      emitter.localOp(OP_LOCAL_TEE, 4);
      emitter.localOp(OP_LOCAL_GET, 2);
      emitter.op(OP_I32_ADD);
      emitter.localOp(OP_LOCAL_SET, 2);
    } else if (kind == 2) {
      emitter.blockVoid(OP_BLOCK);
      emitter.localOp(OP_LOCAL_GET, 2);
      emitter.i32Const(4);
      emitter.op(OP_I32_AND);
      emitter.op(OP_I32_EQZ);
      emitter.op(OP_BR_IF);
      emitter.u32imm(0);
      emitter.localOp(OP_LOCAL_GET, 2);
      emitter.i32Const(5);
      emitter.op(OP_I32_ROTL);
      emitter.localOp(OP_LOCAL_SET, 2);
      emitter.op(OP_END);
    } else {
      emitter.localOp(OP_LOCAL_GET, 2);
      emitter.i32Const(11);
      emitter.op(OP_I32_SUB);
      emitter.localOp(OP_LOCAL_GET, 3);
      emitter.op(OP_I32_LT_S);
      emitter.blockVoid(OP_IF);
      emitter.localOp(OP_LOCAL_GET, 2);
      emitter.i32Const(0x1234);
      emitter.op(OP_I32_XOR);
      emitter.localOp(OP_LOCAL_SET, 2);
      emitter.op(OP_END);
    }
  }

  emitter.localOp(OP_LOCAL_GET, 3);
  emitter.i32Const(1);
  emitter.op(OP_I32_ADD);
  emitter.localOp(OP_LOCAL_SET, 3);
  emitter.op(OP_BR);
  emitter.u32imm(0);
  emitter.op(OP_END);
  emitter.op(OP_END);

  emitter.localOp(OP_LOCAL_GET, 2);
  emitter.op(OP_END);
  return emitter.pos;
}

export function benchmark(): u64 {
  rngState = 0x9e3779b97f4a7c15;
  let checksum = verifyGoldenMetering();
  if (checksum == 0) return 0xdead0001;

  // Test complex br_table dispatcher contract across multiple modes
  const contractLen = buildBrTableContractBody(32);
  const rawContract = executeWasmBody(inBodyBuf, contractLen, 2, 0x12345678, 100000, 0);
  if (load<u32>(rewriteStatsPtr + 24) != 0) return 0xdead0002;

  const meteredContractLen = rewriteFunctionBody(contractLen, METER_MODE_CALL, 0);
  if (meteredContractLen <= contractLen) return 0xdead0003;
  const meteredContract = executeWasmBody(outBodyBuf, meteredContractLen, 2, 0x12345678, 100000, 0);
  if (load<u32>(rewriteStatsPtr + 24) != 0 || meteredContract != rawContract) return 0xdead0004;

  checksum = fnv64(checksum, <u64><u32>rawContract);
  checksum = fnv64(checksum, <u64>(100000 - load<i64>(rewriteStatsPtr + 32)));

  // Rewrite and verify 28 randomized Wasm functions across both metering modes
  for (let round: i32 = 0; round < 28; round++) {
    const seed = nextRand();
    const nBlocks = 4 + <i32>(seed % 8);
    const bodyLen = buildRandomizedBody(seed, nBlocks);
    const arg0: i32 = <i32>(nextRand() & 0xffff);
    const loopIters: i32 = 4 + <i32>(nextRand() % 12);

    const expected = executeWasmBody(inBodyBuf, bodyLen, arg0, loopIters, 200000, 0);
    if (load<u32>(rewriteStatsPtr + 24) != 0) return 0xdead0005;

    const mode: u32 = (round & 1) == 0 ? METER_MODE_CALL : METER_MODE_INLINE_GLOBAL;
    const outLen = rewriteFunctionBody(bodyLen, mode, 0);
    if (outLen <= bodyLen) return 0xdead0006;

    const actual = executeWasmBody(outBodyBuf, outLen, arg0, loopIters, 200000, 0);
    if (load<u32>(rewriteStatsPtr + 24) != 0 || actual != expected) return 0xdead0007;

    const gasUsed = 200000 - load<i64>(rewriteStatsPtr + 32);
    // Verify OOG trap at gasUsed - 1 on every 4th round
    if ((round & 3) == 0) {
      executeWasmBody(outBodyBuf, outLen, arg0, loopIters, gasUsed - 1, 0);
      if (load<u32>(rewriteStatsPtr + 24) != 1) return 0xdead0008;
    }

    checksum = fnv64(checksum, <u64><u32>actual);
    checksum = fnv64(checksum, <u64>gasUsed);
    checksum = fnv64(checksum, <u64>load<u32>(rewriteStatsPtr + 4)); // blockCount
    checksum = fnv64(checksum, load<u64>(rewriteStatsPtr + 16)); // totalStaticCost
    for (let j: i32 = 0; j < outLen; j += 13) {
      checksum = fnv64(checksum, <u64>load<u8>(outBodyBuf + <usize>j));
    }
  }

  return checksum;
}
