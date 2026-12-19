import {
  CodeChunk as CC,
  EFF_ABORT,
  EFF_CHOICE,
  EFF_READER,
  EFF_STATE,
  EFF_WRITER,
  EFF_YIELD,
  OP_ADD,
  OP_CONST,
  OP_DUP,
  OP_EQ,
  OP_HALT,
  OP_JMP,
  OP_JZ,
  OP_LOAD,
  OP_LT,
  OP_MOD,
  OP_MUL,
  OP_PERFORM,
  OP_POP,
  OP_POP_HANDLER,
  OP_PUSH_HANDLER,
  OP_STORE,
  OP_SUB,
  OP_XOR,
} from "./bytecode";

// Note: avoid unused import error; use explicit emit helpers on CodeChunk
export function buildProgram(progId: i32, seed: i32, chunk: CC): void {
  chunk.reset();

  if (progId == 0) {
    // Program 0: Multi-shot Choice + State backtracking search (4-Queens / constraint tuple)
    // Uses EFF_CHOICE (flip -> multi-shot continuation clone, fail -> $exn_fail) + EFF_STATE counter
    // Locals: 0=q0, 1=q1, 2=q2, 3=q3, 4=sol_count, 5=hash_acc
    chunk.emit(OP_CONST, 0); chunk.emit(OP_STORE, 4);
    chunk.emit(OP_CONST, seed ^ 0x1357); chunk.emit(OP_STORE, 5);
    const hState = chunk.emit(OP_PUSH_HANDLER, EFF_STATE, 0, 0);
    const hChoice = chunk.emit(OP_PUSH_HANDLER, EFF_CHOICE, 0, 0);

    // Choose q0 in 0..3 using 2 binary flips: q = flip()*2 + flip()
    chunk.emit(OP_CONST, 0); chunk.emit(OP_PERFORM, EFF_CHOICE, 0);
    chunk.emit(OP_CONST, 2); chunk.emit(OP_MUL);
    chunk.emit(OP_CONST, 0); chunk.emit(OP_PERFORM, EFF_CHOICE, 0);
    chunk.emit(OP_ADD);
    chunk.emit(OP_STORE, 0);

    // Choose q1 in 0..3
    chunk.emit(OP_CONST, 0); chunk.emit(OP_PERFORM, EFF_CHOICE, 0);
    chunk.emit(OP_CONST, 2); chunk.emit(OP_MUL);
    chunk.emit(OP_CONST, 0); chunk.emit(OP_PERFORM, EFF_CHOICE, 0);
    chunk.emit(OP_ADD);
    chunk.emit(OP_STORE, 1);

    // Prune q0 == q1 or |q0 - q1| == 1
    chunk.emit(OP_LOAD, 0); chunk.emit(OP_LOAD, 1); chunk.emit(OP_EQ);
    const jOk0 = chunk.emit(OP_JZ, 0);
    chunk.emit(OP_CONST, 0); chunk.emit(OP_PERFORM, EFF_CHOICE, 1); // fail!
    chunk.patchA(jOk0, chunk.len);

    chunk.emit(OP_LOAD, 0); chunk.emit(OP_LOAD, 1); chunk.emit(OP_SUB);
    chunk.emit(OP_CONST, 1); chunk.emit(OP_EQ);
    const jOk1 = chunk.emit(OP_JZ, 0);
    chunk.emit(OP_CONST, 0); chunk.emit(OP_PERFORM, EFF_CHOICE, 1);
    chunk.patchA(jOk1, chunk.len);

    chunk.emit(OP_LOAD, 1); chunk.emit(OP_LOAD, 0); chunk.emit(OP_SUB);
    chunk.emit(OP_CONST, 1); chunk.emit(OP_EQ);
    const jOk2 = chunk.emit(OP_JZ, 0);
    chunk.emit(OP_CONST, 0); chunk.emit(OP_PERFORM, EFF_CHOICE, 1);
    chunk.patchA(jOk2, chunk.len);

    // Choose q2 in 0..3
    chunk.emit(OP_CONST, 0); chunk.emit(OP_PERFORM, EFF_CHOICE, 0);
    chunk.emit(OP_CONST, 2); chunk.emit(OP_MUL);
    chunk.emit(OP_CONST, 0); chunk.emit(OP_PERFORM, EFF_CHOICE, 0);
    chunk.emit(OP_ADD);
    chunk.emit(OP_STORE, 2);

    // Prune q2 == q0 || q2 == q1 || |q2-q1|==1 || |q2-q0|==2
    chunk.emit(OP_LOAD, 2); chunk.emit(OP_LOAD, 0); chunk.emit(OP_EQ);
    const j2a = chunk.emit(OP_JZ, 0);
    chunk.emit(OP_CONST, 0); chunk.emit(OP_PERFORM, EFF_CHOICE, 1);
    chunk.patchA(j2a, chunk.len);

    chunk.emit(OP_LOAD, 2); chunk.emit(OP_LOAD, 1); chunk.emit(OP_EQ);
    const j2b = chunk.emit(OP_JZ, 0);
    chunk.emit(OP_CONST, 0); chunk.emit(OP_PERFORM, EFF_CHOICE, 1);
    chunk.patchA(j2b, chunk.len);

    chunk.emit(OP_LOAD, 2); chunk.emit(OP_LOAD, 1); chunk.emit(OP_SUB);
    chunk.emit(OP_CONST, 1); chunk.emit(OP_EQ);
    const j2c = chunk.emit(OP_JZ, 0);
    chunk.emit(OP_CONST, 0); chunk.emit(OP_PERFORM, EFF_CHOICE, 1);
    chunk.patchA(j2c, chunk.len);

    chunk.emit(OP_LOAD, 1); chunk.emit(OP_LOAD, 2); chunk.emit(OP_SUB);
    chunk.emit(OP_CONST, 1); chunk.emit(OP_EQ);
    const j2d = chunk.emit(OP_JZ, 0);
    chunk.emit(OP_CONST, 0); chunk.emit(OP_PERFORM, EFF_CHOICE, 1);
    chunk.patchA(j2d, chunk.len);

    // Valid prefix! Increment State counter & mix into local 5
    chunk.emit(OP_CONST, 1);
    chunk.emit(OP_PERFORM, EFF_STATE, 2); // state += 1
    chunk.emit(OP_LOAD, 0); chunk.emit(OP_MUL);
    chunk.emit(OP_LOAD, 1); chunk.emit(OP_ADD);
    chunk.emit(OP_LOAD, 2); chunk.emit(OP_XOR);
    chunk.emit(OP_LOAD, 5); chunk.emit(OP_ADD);
    chunk.emit(OP_STORE, 5);

    const catchChoice = chunk.emit(OP_POP_HANDLER, 0);
    chunk.patchC(hChoice, catchChoice);
    chunk.emit(OP_POP); // discard choice handler state
    const catchState = chunk.emit(OP_POP_HANDLER, 0);
    chunk.patchC(hState, catchState);
    chunk.emit(OP_LOAD, 5);
    chunk.emit(OP_ADD);
    chunk.emit(OP_HALT);
  } else if (progId == 1) {
    // Program 1: Transactional State + Abort rollback vs commit
    // Outer State(100), Inner Abort, Inner State(0) -> inner State rolled back on Abort!
    chunk.emit(OP_CONST, 0); chunk.emit(OP_STORE, 0); // i = 0
    chunk.emit(OP_CONST, seed); chunk.emit(OP_STORE, 1); // acc = seed
    const hOuterState = chunk.emit(OP_PUSH_HANDLER, EFF_STATE, 100, 0);

    const loopHead = chunk.len;
    chunk.emit(OP_LOAD, 0);
    chunk.emit(OP_CONST, 16);
    chunk.emit(OP_LT);
    const jExit = chunk.emit(OP_JZ, 0);

    const hAbort = chunk.emit(OP_PUSH_HANDLER, EFF_ABORT, 0, 0);
    const hInnerState = chunk.emit(OP_PUSH_HANDLER, EFF_STATE, 1, 0);

    // Mutate inner state
    chunk.emit(OP_LOAD, 0); chunk.emit(OP_CONST, 7); chunk.emit(OP_MUL);
    chunk.emit(OP_PERFORM, EFF_STATE, 2);
    chunk.emit(OP_POP);

    // If (i % 3 == 2) abort!
    chunk.emit(OP_LOAD, 0); chunk.emit(OP_CONST, 3); chunk.emit(OP_MOD);
    chunk.emit(OP_CONST, 2); chunk.emit(OP_EQ);
    const jNoAbort = chunk.emit(OP_JZ, 0);
    chunk.emit(OP_LOAD, 0); chunk.emit(OP_CONST, 99); chunk.emit(OP_ADD);
    chunk.emit(OP_PERFORM, EFF_ABORT, 0);
    chunk.emit(OP_POP);
    chunk.patchA(jNoAbort, chunk.len);

    // Otherwise commit inner state to outer accumulator
    const popInner = chunk.emit(OP_POP_HANDLER, 0);
    chunk.patchC(hInnerState, popInner);
    chunk.emit(OP_LOAD, 1); chunk.emit(OP_ADD); chunk.emit(OP_STORE, 1);

    const popAbort = chunk.emit(OP_POP_HANDLER, 0);
    chunk.patchC(hAbort, popAbort);
    chunk.emit(OP_LOAD, 1); chunk.emit(OP_XOR); chunk.emit(OP_STORE, 1);

    // Outer state += (i + 1)
    chunk.emit(OP_LOAD, 0); chunk.emit(OP_CONST, 1); chunk.emit(OP_ADD);
    chunk.emit(OP_PERFORM, EFF_STATE, 2);
    chunk.emit(OP_POP);

    chunk.emit(OP_LOAD, 0); chunk.emit(OP_CONST, 1); chunk.emit(OP_ADD); chunk.emit(OP_STORE, 0);
    chunk.emit(OP_JMP, loopHead);

    chunk.patchA(jExit, chunk.len);
    const popOuter = chunk.emit(OP_POP_HANDLER, 0);
    chunk.patchC(hOuterState, popOuter);
    chunk.emit(OP_LOAD, 1);
    chunk.emit(OP_ADD);
    chunk.emit(OP_HALT);
  } else if (progId == 2) {
    // Program 2: Cooperative Yield generator + Reader + Writer pipeline
    const hWriter = chunk.emit(OP_PUSH_HANDLER, EFF_WRITER, seed, 0);
    const hReader = chunk.emit(OP_PUSH_HANDLER, EFF_READER, (seed & 31) + 5, 0);
    const hYield = chunk.emit(OP_PUSH_HANDLER, EFF_YIELD, 0, 0);

    chunk.emit(OP_CONST, 1); chunk.emit(OP_STORE, 0); // x = 1
    chunk.emit(OP_CONST, 0); chunk.emit(OP_STORE, 1); // k = 0
    const lp = chunk.len;
    chunk.emit(OP_LOAD, 1); chunk.emit(OP_CONST, 20); chunk.emit(OP_LT);
    const jDone = chunk.emit(OP_JZ, 0);

    // x = (x * 3 + ask()) ^ k
    chunk.emit(OP_LOAD, 0); chunk.emit(OP_CONST, 3); chunk.emit(OP_MUL);
    chunk.emit(OP_CONST, 0); chunk.emit(OP_PERFORM, EFF_READER, 0);
    chunk.emit(OP_ADD);
    chunk.emit(OP_LOAD, 1); chunk.emit(OP_XOR);
    chunk.emit(OP_DUP); chunk.emit(OP_STORE, 0);
    // yield(x) -> caught by handler which feeds resume(val * 2 + 1) & emits to writer
    chunk.emit(OP_PERFORM, EFF_YIELD, 0);
    chunk.emit(OP_PERFORM, EFF_WRITER, 0);
    chunk.emit(OP_POP);

    chunk.emit(OP_LOAD, 1); chunk.emit(OP_CONST, 1); chunk.emit(OP_ADD); chunk.emit(OP_STORE, 1);
    chunk.emit(OP_JMP, lp);

    chunk.patchA(jDone, chunk.len);
    const pY = chunk.emit(OP_POP_HANDLER, 0); chunk.patchC(hYield, pY);
    chunk.emit(OP_POP);
    const pR = chunk.emit(OP_POP_HANDLER, 0); chunk.patchC(hReader, pR);
    chunk.emit(OP_POP);
    const pW = chunk.emit(OP_POP_HANDLER, 0); chunk.patchC(hWriter, pW);
    chunk.emit(OP_LOAD, 0);
    chunk.emit(OP_XOR);
    chunk.emit(OP_HALT);
  } else {
    // Program 3: Deep 6-layer nested evidence-vector passing (Reader/State/Writer)
    const h0 = chunk.emit(OP_PUSH_HANDLER, EFF_WRITER, seed ^ 0x9e37, 0);
    const h1 = chunk.emit(OP_PUSH_HANDLER, EFF_STATE, 17, 0);
    const h2 = chunk.emit(OP_PUSH_HANDLER, EFF_READER, 29, 0);
    const h3 = chunk.emit(OP_PUSH_HANDLER, EFF_STATE, 53, 0); // shadows outer state
    const h4 = chunk.emit(OP_PUSH_HANDLER, EFF_READER, 71, 0); // shadows outer reader
    const h5 = chunk.emit(OP_PUSH_HANDLER, EFF_WRITER, 113, 0); // shadows outer writer

    chunk.emit(OP_CONST, 0); chunk.emit(OP_STORE, 0);
    const lp = chunk.len;
    chunk.emit(OP_LOAD, 0); chunk.emit(OP_CONST, 40); chunk.emit(OP_LT);
    const jEnd = chunk.emit(OP_JZ, 0);

    chunk.emit(OP_CONST, 0); chunk.emit(OP_PERFORM, EFF_READER, 0);
    chunk.emit(OP_LOAD, 0); chunk.emit(OP_ADD);
    chunk.emit(OP_PERFORM, EFF_STATE, 2);
    chunk.emit(OP_PERFORM, EFF_WRITER, 0);
    chunk.emit(OP_POP);

    // Every 5 iterations override inner Reader via local_set
    chunk.emit(OP_LOAD, 0); chunk.emit(OP_CONST, 5); chunk.emit(OP_MOD);
    chunk.emit(OP_CONST, 0); chunk.emit(OP_EQ);
    const jSkip = chunk.emit(OP_JZ, 0);
    chunk.emit(OP_LOAD, 0); chunk.emit(OP_CONST, 11); chunk.emit(OP_ADD);
    chunk.emit(OP_PERFORM, EFF_READER, 1);
    chunk.emit(OP_POP);
    chunk.patchA(jSkip, chunk.len);

    chunk.emit(OP_LOAD, 0); chunk.emit(OP_CONST, 1); chunk.emit(OP_ADD); chunk.emit(OP_STORE, 0);
    chunk.emit(OP_JMP, lp);

    chunk.patchA(jEnd, chunk.len);
    const p5 = chunk.emit(OP_POP_HANDLER, 0); chunk.patchC(h5, p5);
    const p4 = chunk.emit(OP_POP_HANDLER, 0); chunk.patchC(h4, p4); chunk.emit(OP_ADD);
    const p3 = chunk.emit(OP_POP_HANDLER, 0); chunk.patchC(h3, p3); chunk.emit(OP_ADD);
    const p2 = chunk.emit(OP_POP_HANDLER, 0); chunk.patchC(h2, p2); chunk.emit(OP_ADD);
    const p1 = chunk.emit(OP_POP_HANDLER, 0); chunk.patchC(h1, p1); chunk.emit(OP_ADD);
    const p0 = chunk.emit(OP_POP_HANDLER, 0); chunk.patchC(h0, p0); chunk.emit(OP_XOR);
    chunk.emit(OP_HALT);
  }
}
