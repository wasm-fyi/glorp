import {
  OP_ADD,
  OP_ARG,
  OP_BAND,
  OP_BOR,
  OP_BXOR,
  OP_CMP_EQ,
  OP_CMP_LT,
  OP_COND_BR,
  OP_CONST_BOOL,
  OP_CONST_INT,
  OP_DIV,
  OP_JMP,
  OP_MUL,
  OP_PHI,
  OP_RET,
  OP_SELECT,
  OP_SEXT16,
  OP_SEXT8,
  OP_SHL,
  OP_SHR,
  OP_STRUCT_FIELD,
  OP_STRUCT_INIT,
  OP_SUB,
  OP_TYPE_INFO,
  emit,
  newBlock,
  resetIR,
} from "./ir";

// Program 0: Zig @sizeOf/@alignOf struct layout & comptime branch elimination
function buildStructLayoutProg(seed: i64): void {
  resetIR();
  const b0 = newBlock();
  const b1 = newBlock(b0);
  const b2 = newBlock(b0);
  const b3 = newBlock(b1, b2);

  const arg0 = emit(b0, OP_ARG, -1, -1, -1, 0);
  const szVec = emit(b0, OP_TYPE_INFO, -1, -1, -1, 4, 0);   // 16
  const alHdr = emit(b0, OP_TYPE_INFO, -1, -1, -1, 5, 1);   // 8
  const szHdr = emit(b0, OP_TYPE_INFO, -1, -1, -1, 5, 0);   // 24
  const cfg = emit(b0, OP_STRUCT_INIT, szVec, alHdr);       // { 16, 8 }
  const stride = emit(b0, OP_STRUCT_FIELD, cfg, -1, -1, 0); // 16
  const align = emit(b0, OP_STRUCT_FIELD, cfg, -1, -1, 1);  // 8
  const isPow2 = emit(b0, OP_BAND, align, emit(b0, OP_SUB, align, emit(b0, OP_CONST_INT, -1, -1, -1, 1)));
  const cond = emit(b0, OP_CMP_EQ, isPow2, emit(b0, OP_CONST_INT, -1, -1, -1, 0));
  emit(b0, OP_COND_BR, cond, -1, -1, b1, b2);

  // b1 (comptime taken): specialize aligned offset for runtime arg0
  const mask = emit(b1, OP_SUB, stride, emit(b1, OP_CONST_INT, -1, -1, -1, 1)); // 15
  const aligned = emit(b1, OP_BAND, emit(b1, OP_ADD, arg0, mask), emit(b1, OP_BXOR, mask, emit(b1, OP_CONST_INT, -1, -1, -1, -1)));
  const r1 = emit(b1, OP_ADD, aligned, szHdr);
  emit(b1, OP_JMP, -1, -1, -1, b3);

  // b2 (dead arm pruned at comptime)
  const r2 = emit(b2, OP_MUL, arg0, emit(b2, OP_CONST_INT, -1, -1, -1, seed + 99));
  emit(b2, OP_JMP, -1, -1, -1, b3);

  // b3: merge phi (b2 dead -> folds directly to r1)
  const merged = emit(b3, OP_PHI, r1, r2);
  emit(b3, OP_RET, merged);
}

// Program 1: Comptime struct config passed through SELECT & PHI + algebraic simplification
function buildComptimeStructSelect(seed: i64): void {
  resetIR();
  const b0 = newBlock();

  const x = emit(b0, OP_ARG, -1, -1, -1, 0);
  const y = emit(b0, OP_ARG, -1, -1, -1, 1);

  const cA = emit(b0, OP_CONST_INT, -1, -1, -1, 17 + (seed & 15));
  const cB = emit(b0, OP_CONST_INT, -1, -1, -1, 5);
  const sTrue = emit(b0, OP_STRUCT_INIT, cA, cB);
  const sFalse = emit(b0, OP_STRUCT_INIT, cB, cA);
  const pick = emit(b0, OP_CMP_LT, cB, cA); // true
  const chosen = emit(b0, OP_SELECT, pick, sTrue, sFalse);
  const f0 = emit(b0, OP_STRUCT_FIELD, chosen, -1, -1, 0);
  const f1 = emit(b0, OP_STRUCT_FIELD, chosen, -1, -1, 1);

  // Algebraic identities mixed with runtime x, y
  const zero = emit(b0, OP_BXOR, x, x);                      // -> 0
  const mulZero = emit(b0, OP_MUL, y, zero);                 // -> 0
  const addZero = emit(b0, OP_ADD, x, mulZero);              // -> x
  const shift = emit(b0, OP_SHL, f0, emit(b0, OP_CONST_INT, -1, -1, -1, 2));
  const sx = emit(b0, OP_SEXT8, emit(b0, OP_CONST_INT, -1, -1, -1, 0xfe)); // -> -2
  const sum = emit(b0, OP_ADD, emit(b0, OP_ADD, addZero, shift), emit(b0, OP_SUB, f1, sx));
  emit(b0, OP_RET, sum);
}

// Program 2: Runtime diamond CFG with comptime sub-expressions & sext16 folding
function buildMixedDiamond(seed: i64): void {
  resetIR();
  const b0 = newBlock();
  const b1 = newBlock(b0);
  const b2 = newBlock(b0);
  const b3 = newBlock(b1, b2);

  const x = emit(b0, OP_ARG, -1, -1, -1, 0);
  const y = emit(b0, OP_ARG, -1, -1, -1, 1);
  const cConst = emit(b0, OP_MUL, emit(b0, OP_CONST_INT, -1, -1, -1, 12), emit(b0, OP_CONST_INT, -1, -1, -1, (seed & 7) + 3));
  const cSext = emit(b0, OP_SEXT16, emit(b0, OP_CONST_INT, -1, -1, -1, 0xff80)); // -128
  const cond = emit(b0, OP_CMP_LT, x, y);
  emit(b0, OP_COND_BR, cond, -1, -1, b1, b2);

  const v1 = emit(b1, OP_ADD, x, cConst);
  const s1 = emit(b1, OP_STRUCT_INIT, v1, cSext);
  emit(b1, OP_JMP, -1, -1, -1, b3);

  const v2 = emit(b2, OP_SUB, y, cSext);
  const s2 = emit(b2, OP_STRUCT_INIT, v2, cSext);
  emit(b2, OP_JMP, -1, -1, -1, b3);

  const phi = emit(b3, OP_PHI, s1, s2);
  const p0 = emit(b3, OP_STRUCT_FIELD, phi, -1, -1, 0);
  const p1 = emit(b3, OP_STRUCT_FIELD, phi, -1, -1, 1);
  const out = emit(b3, OP_BXOR, p0, p1);
  emit(b3, OP_RET, out);
}

// Program 3: Comptime inline loop unroller simulation (constant polynomial + shift/div fold)
function buildComptimePoly(seed: i64): void {
  resetIR();
  const b0 = newBlock();
  const x = emit(b0, OP_ARG, -1, -1, -1, 0);
  let coeff = emit(b0, OP_CONST_INT, -1, -1, -1, (seed & 31) + 3);
  let acc = emit(b0, OP_CONST_INT, -1, -1, -1, 1);

  for (let i: i32 = 0; i < 6; i++) {
    const step = emit(b0, OP_CONST_INT, -1, -1, -1, i + 2);
    coeff = emit(b0, OP_DIV, emit(b0, OP_MUL, coeff, step), emit(b0, OP_CONST_INT, -1, -1, -1, 2));
    acc = emit(b0, OP_BOR, emit(b0, OP_SHR, acc, emit(b0, OP_CONST_INT, -1, -1, -1, 1)), coeff);
  }

  const dyn = emit(b0, OP_ADD, emit(b0, OP_MUL, x, emit(b0, OP_CONST_INT, -1, -1, -1, 1)), acc);
  const selfEq = emit(b0, OP_CMP_EQ, dyn, dyn); // always true (1)
  const res = emit(b0, OP_SELECT, selfEq, dyn, emit(b0, OP_CONST_INT, -1, -1, -1, 9999));
  emit(b0, OP_RET, res);
}

export function buildCorpusCase(idx: i32, seed: i64): void {
  const kind = idx & 3;
  if (kind == 0) buildStructLayoutProg(seed);
  else if (kind == 1) buildComptimeStructSelect(seed);
  else if (kind == 2) buildMixedDiamond(seed);
  else buildComptimePoly(seed);
}
