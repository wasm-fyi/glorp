import { allocI32Array } from "./heap";
import {
  BIND_CON,
  BIND_FUN,
  BIND_THK,
  EXPR_APP,
  EXPR_CASE,
  EXPR_CON,
  EXPR_LET,
  EXPR_LIT,
  EXPR_PRIM,
  EXPR_VAR,
  StgAlt,
  StgBind,
  StgExpr,
} from "./stg_ast";

// STG flat bytecode opcodes matching src/stg_gc_rt.wat
const OP_ALLOC_INT: i32 = 0;
const OP_ALLOC_CON: i32 = 1;
const OP_ALLOC_THK: i32 = 2;
const OP_ALLOC_FUN: i32 = 3;
const OP_PATCH_THK: i32 = 4;
const OP_PATCH_FUN: i32 = 5;
const OP_PRIM_BIN: i32 = 6;
const OP_UNPACK_CON: i32 = 7;
const OP_COPY_REF: i32 = 8;
const OP_RETURN_VAL: i32 = 9;
const OP_ENTER: i32 = 10;
const OP_TAIL_APP: i32 = 11;
const OP_CASE: i32 = 12;
const OP_CASE_DISP: i32 = 13;

class CodeBlock {
  id: i32;
  arity: i32;
  nEnv: i32;
  nLocals: i32;
  words: i32[];

  constructor(id: i32, arity: i32, nEnv: i32) {
    this.id = id;
    this.arity = arity;
    this.nEnv = nEnv;
    this.nLocals = arity;
    this.words = [];
  }
}

class ScopeMap {
  names: i32[];
  slots: i32[]; // 0..0xffff = local, 0x10000 | idx = env

  constructor() {
    this.names = [];
    this.slots = [];
  }

  clone(): ScopeMap {
    const c = new ScopeMap();
    for (let i = 0; i < this.names.length; i++) {
      c.names.push(this.names[i]);
      c.slots.push(this.slots[i]);
    }
    return c;
  }

  set(nameId: i32, slotRef: i32): void {
    for (let i = 0; i < this.names.length; i++) {
      if (this.names[i] == nameId) {
        this.slots[i] = slotRef;
        return;
      }
    }
    this.names.push(nameId);
    this.slots.push(slotRef);
  }

  get(nameId: i32): i32 {
    for (let i = this.names.length - 1; i >= 0; i--) {
      if (this.names[i] == nameId) {
        return this.slots[i];
      }
    }
    return -1;
  }
}

function addUnique(list: i32[], v: i32): void {
  for (let i = 0; i < list.length; i++) {
    if (list[i] == v) return;
  }
  list.push(v);
}

function containsId(list: i32[], v: i32): bool {
  for (let i = 0; i < list.length; i++) {
    if (list[i] == v) return true;
  }
  return false;
}

function collectFreeVars(expr: StgExpr, bound: i32[], out: i32[]): void {
  switch (expr.kind) {
    case EXPR_LIT:
      return;
    case EXPR_VAR:
      if (!containsId(bound, expr.varId)) addUnique(out, expr.varId);
      return;
    case EXPR_CON:
      for (let i = 0; i < expr.argVars.length; i++) {
        if (!containsId(bound, expr.argVars[i])) addUnique(out, expr.argVars[i]);
      }
      return;
    case EXPR_PRIM:
      collectFreeVars(expr.lhs!, bound, out);
      collectFreeVars(expr.rhs!, bound, out);
      return;
    case EXPR_APP:
      if (!containsId(bound, expr.fnVar)) addUnique(out, expr.fnVar);
      for (let i = 0; i < expr.argVars.length; i++) {
        if (!containsId(bound, expr.argVars[i])) addUnique(out, expr.argVars[i]);
      }
      return;
    case EXPR_LET: {
      const innerBound = bound.slice(0);
      if (expr.isRec) {
        for (let i = 0; i < expr.binds.length; i++) {
          addUnique(innerBound, expr.binds[i].nameId);
        }
      }
      for (let i = 0; i < expr.binds.length; i++) {
        const b = expr.binds[i];
        const bScope = expr.isRec ? innerBound : bound;
        if (b.kind == BIND_CON) {
          for (let j = 0; j < b.conArgs.length; j++) {
            if (!containsId(bScope, b.conArgs[j])) addUnique(out, b.conArgs[j]);
          }
        } else if (b.kind == BIND_THK) {
          collectFreeVars(b.body!, bScope, out);
        } else {
          const funBound = bScope.slice(0);
          for (let j = 0; j < b.params.length; j++) {
            addUnique(funBound, b.params[j]);
          }
          collectFreeVars(b.body!, funBound, out);
        }
      }
      if (!expr.isRec) {
        for (let i = 0; i < expr.binds.length; i++) {
          addUnique(innerBound, expr.binds[i].nameId);
        }
      }
      collectFreeVars(expr.body!, innerBound, out);
      return;
    }
    case EXPR_CASE: {
      collectFreeVars(expr.scrut!, bound, out);
      const baseBound = bound.slice(0);
      if (expr.scrutBind >= 0) addUnique(baseBound, expr.scrutBind);
      for (let i = 0; i < expr.alts.length; i++) {
        const a = expr.alts[i];
        const altBound = baseBound.slice(0);
        for (let j = 0; j < a.bindFields.length; j++) {
          if (a.bindFields[j] >= 0) addUnique(altBound, a.bindFields[j]);
        }
        collectFreeVars(a.body, altBound, out);
      }
      if (expr.defAlt !== null) {
        collectFreeVars(expr.defAlt!, baseBound, out);
      }
      return;
    }
  }
}

export class StgCompiler {
  blocks: CodeBlock[];

  constructor() {
    this.blocks = [];
  }

  private newBlock(arity: i32, nEnv: i32): CodeBlock {
    const id = this.blocks.length;
    const b = new CodeBlock(id, arity, nEnv);
    this.blocks.push(b);
    return b;
  }

  private allocLocal(blk: CodeBlock): i32 {
    const idx = blk.nLocals;
    blk.nLocals += 1;
    return idx;
  }

  private compileSubExprToRef(blk: CodeBlock, scope: ScopeMap, e: StgExpr): i32 {
    if (e.kind == EXPR_VAR) {
      return scope.get(e.varId);
    }
    if (e.kind == EXPR_LIT) {
      const dst = this.allocLocal(blk);
      blk.words.push(OP_ALLOC_INT);
      blk.words.push(dst);
      blk.words.push(e.litVal);
      return dst;
    }
    if (e.kind == EXPR_PRIM) {
      const lref = this.compileSubExprToRef(blk, scope, e.lhs!);
      const rref = this.compileSubExprToRef(blk, scope, e.rhs!);
      const dst = this.allocLocal(blk);
      blk.words.push(OP_PRIM_BIN);
      blk.words.push(dst);
      blk.words.push(e.primOp);
      blk.words.push(lref);
      blk.words.push(rref);
      return dst;
    }
    // Wrap general subexpression in a thunk for lazy evaluation
    const fvs: i32[] = [];
    collectFreeVars(e, [], fvs);
    const thkEnvVars: i32[] = [];
    const thkScope = new ScopeMap();
    for (let i = 0; i < fvs.length; i++) {
      const v = fvs[i];
      if (scope.get(v) >= 0) {
        const envIdx = thkEnvVars.length;
        thkEnvVars.push(v);
        thkScope.set(v, 0x10000 | envIdx);
      }
    }
    const thkBlk = this.newBlock(0, thkEnvVars.length);
    this.compileExpr(thkBlk, thkScope, e);

    const dst = this.allocLocal(blk);
    blk.words.push(OP_ALLOC_THK);
    blk.words.push(dst);
    blk.words.push(thkBlk.id);
    blk.words.push(thkEnvVars.length);
    for (let i = 0; i < thkEnvVars.length; i++) {
      blk.words.push(scope.get(thkEnvVars[i]));
    }
    return dst;
  }

  private compileExpr(blk: CodeBlock, scope: ScopeMap, expr: StgExpr): void {
    switch (expr.kind) {
      case EXPR_LIT: {
        const dst = this.allocLocal(blk);
        blk.words.push(OP_ALLOC_INT);
        blk.words.push(dst);
        blk.words.push(expr.litVal);
        blk.words.push(OP_RETURN_VAL);
        blk.words.push(dst);
        return;
      }
      case EXPR_VAR: {
        const r = scope.get(expr.varId);
        blk.words.push(OP_ENTER);
        blk.words.push(r);
        return;
      }
      case EXPR_CON: {
        const dst = this.allocLocal(blk);
        blk.words.push(OP_ALLOC_CON);
        blk.words.push(dst);
        blk.words.push(expr.conTag);
        blk.words.push(expr.argVars.length);
        for (let i = 0; i < expr.argVars.length; i++) {
          blk.words.push(scope.get(expr.argVars[i]));
        }
        blk.words.push(OP_RETURN_VAL);
        blk.words.push(dst);
        return;
      }
      case EXPR_PRIM: {
        const lref = this.compileSubExprToRef(blk, scope, expr.lhs!);
        const rref = this.compileSubExprToRef(blk, scope, expr.rhs!);
        const dst = this.allocLocal(blk);
        blk.words.push(OP_PRIM_BIN);
        blk.words.push(dst);
        blk.words.push(expr.primOp);
        blk.words.push(lref);
        blk.words.push(rref);
        blk.words.push(OP_RETURN_VAL);
        blk.words.push(dst);
        return;
      }
      case EXPR_APP: {
        const fnRef = scope.get(expr.fnVar);
        if (expr.argVars.length == 0) {
          blk.words.push(OP_ENTER);
          blk.words.push(fnRef);
          return;
        }
        blk.words.push(OP_TAIL_APP);
        blk.words.push(fnRef);
        blk.words.push(expr.argVars.length);
        for (let i = 0; i < expr.argVars.length; i++) {
          blk.words.push(scope.get(expr.argVars[i]));
        }
        return;
      }
      case EXPR_LET: {
        const innerScope = scope.clone();
        const bindLocals: i32[] = [];
        const bindFvs: i32[][] = [];
        const bindBlocks: i32[] = [];

        if (expr.isRec) {
          for (let i = 0; i < expr.binds.length; i++) {
            const loc = this.allocLocal(blk);
            bindLocals.push(loc);
            innerScope.set(expr.binds[i].nameId, loc);
          }
        }

        // First pass: determine free vars and allocate closures/thunks/cons
        for (let i = 0; i < expr.binds.length; i++) {
          const b = expr.binds[i];
          const prevScope = innerScope.clone();
          const loc = expr.isRec ? bindLocals[i] : this.allocLocal(blk);
          if (!expr.isRec) {
            bindLocals.push(loc);
            innerScope.set(b.nameId, loc);
          }

          if (b.kind == BIND_CON) {
            bindFvs.push([]);
            bindBlocks.push(-1);
            blk.words.push(OP_ALLOC_CON);
            blk.words.push(loc);
            blk.words.push(b.conTag);
            blk.words.push(b.conArgs.length);
            for (let j = 0; j < b.conArgs.length; j++) {
              blk.words.push(prevScope.get(b.conArgs[j]));
            }
          } else {
            const bound: i32[] = [];
            if (b.kind == BIND_FUN) {
              for (let j = 0; j < b.params.length; j++) bound.push(b.params[j]);
            }
            const rawFvs: i32[] = [];
            collectFreeVars(b.body!, bound, rawFvs);
            const envVars: i32[] = [];
            for (let j = 0; j < rawFvs.length; j++) {
              if (prevScope.get(rawFvs[j]) >= 0) envVars.push(rawFvs[j]);
            }
            bindFvs.push(envVars);
            const arity = b.kind == BIND_FUN ? b.params.length : 0;
            const childBlk = this.newBlock(arity, envVars.length);
            bindBlocks.push(childBlk.id);

            const childScope = new ScopeMap();
            for (let j = 0; j < envVars.length; j++) {
              childScope.set(envVars[j], 0x10000 | j);
            }
            if (b.kind == BIND_FUN) {
              for (let j = 0; j < b.params.length; j++) {
                childScope.set(b.params[j], j);
              }
            }
            this.compileExpr(childBlk, childScope, b.body!);

            if (b.kind == BIND_THK) {
              blk.words.push(OP_ALLOC_THK);
              blk.words.push(loc);
              blk.words.push(childBlk.id);
              blk.words.push(envVars.length);
              for (let j = 0; j < envVars.length; j++) {
                // For letrec, leave null placeholder (-1) and patch after all bindings exist
                blk.words.push(expr.isRec ? -1 : prevScope.get(envVars[j]));
              }
            } else {
              blk.words.push(OP_ALLOC_FUN);
              blk.words.push(loc);
              blk.words.push(childBlk.id);
              blk.words.push(b.params.length);
              blk.words.push(envVars.length);
              for (let j = 0; j < envVars.length; j++) {
                blk.words.push(expr.isRec ? -1 : prevScope.get(envVars[j]));
              }
            }
          }
        }

        // Second pass for letrec: patch all env references after every binding exists!
        if (expr.isRec) {
          for (let i = 0; i < expr.binds.length; i++) {
            const b = expr.binds[i];
            if (b.kind == BIND_CON) continue;
            const envVars = bindFvs[i];
            const patchOp = b.kind == BIND_THK ? OP_PATCH_THK : OP_PATCH_FUN;
            for (let j = 0; j < envVars.length; j++) {
              blk.words.push(patchOp);
              blk.words.push(bindLocals[i]);
              blk.words.push(j);
              blk.words.push(innerScope.get(envVars[j]));
            }
          }
        }

        this.compileExpr(blk, innerScope, expr.body!);
        return;
      }
      case EXPR_CASE: {
        // Compute free variables needed across all case alternatives
        const rawFvs: i32[] = [];
        const altBoundBase: i32[] = [];
        if (expr.scrutBind >= 0) altBoundBase.push(expr.scrutBind);
        for (let i = 0; i < expr.alts.length; i++) {
          const a = expr.alts[i];
          const b = altBoundBase.slice(0);
          for (let j = 0; j < a.bindFields.length; j++) {
            if (a.bindFields[j] >= 0) addUnique(b, a.bindFields[j]);
          }
          collectFreeVars(a.body, b, rawFvs);
        }
        if (expr.defAlt !== null) {
          collectFreeVars(expr.defAlt!, altBoundBase, rawFvs);
        }
        const envVars: i32[] = [];
        for (let i = 0; i < rawFvs.length; i++) {
          if (scope.get(rawFvs[i]) >= 0) envVars.push(rawFvs[i]);
        }

        // Continuation dispatch block: local[0] = scrutinized WHNF
        const contBlk = this.newBlock(1, envVars.length);
        const contScope = new ScopeMap();
        for (let i = 0; i < envVars.length; i++) {
          contScope.set(envVars[i], 0x10000 | i);
        }
        if (expr.scrutBind >= 0) {
          contScope.set(expr.scrutBind, 0);
        }

        // Compile default alternative block
        let defBlkId: i32 = -1;
        if (expr.defAlt !== null) {
          const defBlk = this.newBlock(1, envVars.length);
          defBlkId = defBlk.id;
          this.compileExpr(defBlk, contScope.clone(), expr.defAlt!);
        } else {
          const fallbackBlk = this.newBlock(1, envVars.length);
          defBlkId = fallbackBlk.id;
          fallbackBlk.words.push(OP_RETURN_VAL);
          fallbackBlk.words.push(0);
        }

        // Compile each alternative block
        const altPairs: i32[] = [];
        for (let i = 0; i < expr.alts.length; i++) {
          const a = expr.alts[i];
          const altBlk = this.newBlock(1, envVars.length);
          const altScope = contScope.clone();
          for (let j = 0; j < a.bindFields.length; j++) {
            if (a.bindFields[j] >= 0) {
              const fieldLoc = this.allocLocal(altBlk);
              altBlk.words.push(OP_UNPACK_CON);
              altBlk.words.push(0);
              altBlk.words.push(j);
              altBlk.words.push(fieldLoc);
              altScope.set(a.bindFields[j], fieldLoc);
            }
          }
          this.compileExpr(altBlk, altScope, a.body);
          altPairs.push(a.tag);
          altPairs.push(altBlk.id);
        }

        contBlk.words.push(OP_CASE_DISP);
        contBlk.words.push(0);
        contBlk.words.push(defBlkId);
        contBlk.words.push(expr.alts.length);
        for (let i = 0; i < altPairs.length; i++) {
          contBlk.words.push(altPairs[i]);
        }

        // Scrutinize scrut in current block -> pushes CaseFrame(contBlk.id, envVars) and tail-enters scrut
        const scrutRef = this.compileSubExprToRef(blk, scope, expr.scrut!);
        blk.words.push(OP_CASE);
        blk.words.push(scrutRef);
        blk.words.push(contBlk.id);
        blk.words.push(envVars.length);
        for (let i = 0; i < envVars.length; i++) {
          blk.words.push(scope.get(envVars[i]));
        }
        return;
      }
    }
  }

  compile(root: StgExpr): usize {
    const entryBlk = this.newBlock(0, 0);
    this.compileExpr(entryBlk, new ScopeMap(), root);

    const nBlocks = this.blocks.length;
    const headerWords = 3 + nBlocks * 5;
    let totalCodeWords = 0;
    for (let i = 0; i < nBlocks; i++) {
      totalCodeWords += this.blocks[i].words.length;
    }

    const basePtr = allocI32Array(headerWords + totalCodeWords);
    store<i32>(basePtr, nBlocks);
    store<i32>(basePtr + 4, entryBlk.id);
    store<i32>(basePtr + 8, 12);

    let codeByteOff = headerWords * 4;
    for (let i = 0; i < nBlocks; i++) {
      const b = this.blocks[i];
      const descPtr = basePtr + 12 + i * 20;
      store<i32>(descPtr, codeByteOff);
      store<i32>(descPtr + 4, b.words.length);
      store<i32>(descPtr + 8, b.arity);
      store<i32>(descPtr + 12, b.nEnv);
      store<i32>(descPtr + 16, b.nLocals);

      const codePtr = basePtr + codeByteOff;
      for (let w = 0; w < b.words.length; w++) {
        store<i32>(codePtr + w * 4, b.words[w]);
      }
      codeByteOff += b.words.length * 4;
    }

    return basePtr;
  }
}
