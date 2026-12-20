import "./abort";
import { evalBrilFunction, gNumFuncs } from "./bril_ir";
import { parseBrilJson } from "./json_parser";
import { OptStats, optimizeFunctionSSA } from "./ssa_opt";
import { emitWasmModule, wasmBuf, wasmLen } from "./wasm_emit";

@inline
function mix64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 0x100000001b3;
  h ^= h >>> 33;
  h *= 0xff51afd7ed558ccd;
  h ^= h >>> 33;
  return h;
}

const gStats = new OptStats();

function resetStats(): void {
  gStats.phisInserted = 0;
  gStats.lvnFolded = 0;
  gStats.lvnEliminated = 0;
  gStats.tdceRemoved = 0;
  gStats.liveInstrsBefore = 0;
  gStats.liveInstrsAfter = 0;
}

// Embedded Bril JSON programs
const BRIL_FIB_LOOP: string =
  '{"functions":[{"name":"fib","args":[{"name":"n","type":"int"}],"instrs":[' +
  '{"op":"const","dest":"a","type":"int","value":0},' +
  '{"op":"const","dest":"b","type":"int","value":1},' +
  '{"op":"const","dest":"i","type":"int","value":0},' +
  '{"op":"const","dest":"one","type":"int","value":1},' +
  '{"op":"const","dest":"dead1","type":"int","value":42},' +
  '{"op":"add","dest":"dead2","type":"int","args":["dead1","one"]},' +
  '{"label":"loop"},' +
  '{"op":"lt","dest":"cond","type":"bool","args":["i","n"]},' +
  '{"op":"br","args":["cond"],"labels":["body","done"]},' +
  '{"label":"body"},' +
  '{"op":"add","dest":"next","type":"int","args":["a","b"]},' +
  '{"op":"id","dest":"a","type":"int","args":["b"]},' +
  '{"op":"id","dest":"b","type":"int","args":["next"]},' +
  '{"op":"add","dest":"i","type":"int","args":["i","one"]},' +
  '{"op":"jmp","labels":["loop"]},' +
  '{"label":"done"},' +
  '{"op":"ret","args":["a"]}' +
  ']}]}';

const BRIL_DIAMOND_REDUNDANT: string =
  '{"functions":[{"name":"diamond","args":[{"name":"x","type":"int"},{"name":"y","type":"int"}],"instrs":[' +
  '{"op":"const","dest":"c1","type":"int","value":3},' +
  '{"op":"const","dest":"c2","type":"int","value":4},' +
  '{"op":"add","dest":"c3","type":"int","args":["c1","c2"]},' +
  '{"op":"add","dest":"s1","type":"int","args":["x","y"]},' +
  '{"op":"add","dest":"s2","type":"int","args":["y","x"]},' +
  '{"op":"mul","dest":"p1","type":"int","args":["s1","c3"]},' +
  '{"op":"mul","dest":"p2","type":"int","args":["s2","c3"]},' +
  '{"op":"sub","dest":"zero","type":"int","args":["p1","p2"]},' +
  '{"op":"lt","dest":"cmp","type":"bool","args":["x","y"]},' +
  '{"op":"br","args":["cmp"],"labels":["then","else"]},' +
  '{"label":"then"},' +
  '{"op":"add","dest":"res","type":"int","args":["p1","zero"]},' +
  '{"op":"jmp","labels":["join"]},' +
  '{"label":"else"},' +
  '{"op":"add","dest":"res","type":"int","args":["p2","c3"]},' +
  '{"label":"join"},' +
  '{"op":"ret","args":["res"]}' +
  ']}]}';

const BRIL_GCD_EUCLID: string =
  '{"functions":[{"name":"gcd","args":[{"name":"a","type":"int"},{"name":"b","type":"int"}],"instrs":[' +
  '{"op":"const","dest":"z","type":"int","value":0},' +
  '{"op":"const","dest":"one","type":"int","value":1},' +
  '{"label":"hdr"},' +
  '{"op":"eq","dest":"done_cmp","type":"bool","args":["b","z"]},' +
  '{"op":"br","args":["done_cmp"],"labels":["exit","step"]},' +
  '{"label":"step"},' +
  '{"op":"div","dest":"q","type":"int","args":["a","b"]},' +
  '{"op":"mul","dest":"qb","type":"int","args":["q","b"]},' +
  '{"op":"sub","dest":"r","type":"int","args":["a","qb"]},' +
  '{"op":"id","dest":"a","type":"int","args":["b"]},' +
  '{"op":"id","dest":"b","type":"int","args":["r"]},' +
  '{"op":"jmp","labels":["hdr"]},' +
  '{"label":"exit"},' +
  '{"op":"ret","args":["a"]}' +
  ']}]}';

const BRIL_SUM_SQUARES: string =
  '{"functions":[{"name":"sumsq","args":[{"name":"n","type":"int"}],"instrs":[' +
  '{"op":"const","dest":"acc","type":"int","value":0},' +
  '{"op":"const","dest":"i","type":"int","value":1},' +
  '{"op":"const","dest":"one","type":"int","value":1},' +
  '{"op":"const","dest":"unused","type":"int","value":999},' +
  '{"op":"mul","dest":"unused2","type":"int","args":["unused","one"]},' +
  '{"label":"loop"},' +
  '{"op":"le","dest":"cond","type":"bool","args":["i","n"]},' +
  '{"op":"br","args":["cond"],"labels":["body","end"]},' +
  '{"label":"body"},' +
  '{"op":"mul","dest":"sq","type":"int","args":["i","i"]},' +
  '{"op":"mul","dest":"sq_dup","type":"int","args":["i","i"]},' +
  '{"op":"add","dest":"acc","type":"int","args":["acc","sq"]},' +
  '{"op":"add","dest":"acc2_dead","type":"int","args":["acc","sq_dup"]},' +
  '{"op":"add","dest":"i","type":"int","args":["i","one"]},' +
  '{"op":"jmp","labels":["loop"]},' +
  '{"label":"end"},' +
  '{"op":"ret","args":["acc"]}' +
  ']}]}';

// Function table dispatch (exercises Wasm reference-types / table / call_indirect)
type ProgramFn = (a: i64, b: i64) => i64;
const postHandlers: StaticArray<ProgramFn> = [
  (a: i64, b: i64): i64 => a ^ b,
  (a: i64, b: i64): i64 => a + b * 3,
];

function runAndVerifyProgram(json: string, a0: i64, a1: i64, handlerIdx: i32): u64 {
  if (!parseBrilJson(json)) return 0xDEAD0001;
  const preVal = evalBrilFunction(0, a0, a1);

  resetStats();
  for (let f: i32 = 0; f < gNumFuncs; f++) {
    optimizeFunctionSSA(f, gStats);
  }
  const postVal = evalBrilFunction(0, a0, a1);
  if (preVal != postVal) return 0xDEAD0002;

  const byteLen = emitWasmModule();
  if (byteLen < 16) return 0xDEAD0003;
  // Validate Wasm magic header: 00 61 73 6d 01 00 00 00
  if (
    unchecked(wasmBuf[0]) != 0x00 ||
    unchecked(wasmBuf[1]) != 0x61 ||
    unchecked(wasmBuf[2]) != 0x73 ||
    unchecked(wasmBuf[3]) != 0x6d ||
    unchecked(wasmBuf[4]) != 0x01
  ) {
    return 0xDEAD0004;
  }

  let h: u64 = 0xcbf29ce484222325;
  h = mix64(h, <u64>postVal);
  h = mix64(h, <u64>gStats.phisInserted);
  h = mix64(h, <u64>gStats.lvnFolded);
  h = mix64(h, <u64>gStats.lvnEliminated);
  h = mix64(h, <u64>gStats.tdceRemoved);
  h = mix64(h, <u64>gStats.liveInstrsAfter);
  h = mix64(h, <u64>byteLen);
  h = mix64(h, <u64>unchecked(postHandlers[handlerIdx & 1])(preVal, <i64>byteLen));

  for (let i: i32 = 0; i < wasmLen; i++) {
    h = mix64(h, <u64>unchecked(wasmBuf[i]));
  }
  return h;
}

export function benchmark(): u64 {
  // KAT 1: fib(12) == 144, dead instructions eliminated
  if (!parseBrilJson(BRIL_FIB_LOOP)) return 0xDEAD0010;
  if (evalBrilFunction(0, 12, 0) != 144) return 0xDEAD0011;
  resetStats();
  optimizeFunctionSSA(0, gStats);
  if (evalBrilFunction(0, 12, 0) != 144) return 0xDEAD0012;
  if (gStats.phisInserted == 0 || gStats.tdceRemoved < 2) return 0xDEAD0013;

  // KAT 2: gcd(1071, 462) == 21
  if (!parseBrilJson(BRIL_GCD_EUCLID)) return 0xDEAD0014;
  if (evalBrilFunction(0, 1071, 462) != 21) return 0xDEAD0015;

  // KAT 3: diamond redundant arithmetic LVN+TDCE
  if (!parseBrilJson(BRIL_DIAMOND_REDUNDANT)) return 0xDEAD0016;
  const dPre = evalBrilFunction(0, 10, 20);
  if (dPre != 210) return 0xDEAD0017;
  resetStats();
  optimizeFunctionSSA(0, gStats);
  if (evalBrilFunction(0, 10, 20) != dPre) return 0xDEAD0018;
  if (gStats.lvnEliminated == 0 || gStats.lvnFolded == 0) return 0xDEAD0019;

  let h: u64 = 14695981039346656037;
  for (let pass: i32 = 0; pass < 4; pass++) {
    const r0 = runAndVerifyProgram(BRIL_FIB_LOOP, 10 + pass * 3, 0, pass);
    if ((r0 >> 16) == 0xDEAD) return r0;
    h = mix64(h, r0);

    const r1 = runAndVerifyProgram(BRIL_DIAMOND_REDUNDANT, 7 + pass * 5, 19 - pass * 2, pass + 1);
    if ((r1 >> 16) == 0xDEAD) return r1;
    h = mix64(h, r1);

    const r2 = runAndVerifyProgram(BRIL_GCD_EUCLID, 1071 + pass * 42, 462 + pass * 14, pass);
    if ((r2 >> 16) == 0xDEAD) return r2;
    h = mix64(h, r2);

    const r3 = runAndVerifyProgram(BRIL_SUM_SQUARES, 8 + pass * 4, 0, pass + 1);
    if ((r3 >> 16) == 0xDEAD) return r3;
    h = mix64(h, r3);
  }

  return h;
}
