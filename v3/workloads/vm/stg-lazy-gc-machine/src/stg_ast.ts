// Spineless Tagless G-machine (STG) Abstract Syntax Tree

export const CON_NIL: i32 = 0;
export const CON_CONS: i32 = 1;
export const CON_PAIR: i32 = 2;
export const CON_LEAF: i32 = 3;
export const CON_BRANCH: i32 = 4;
export const CON_TRUE: i32 = 5;
export const CON_FALSE: i32 = 6;
export const CON_BLACKHOLE: i32 = 99;

export const PRIM_ADD: i32 = 0;
export const PRIM_SUB: i32 = 1;
export const PRIM_MUL: i32 = 2;
export const PRIM_DIV: i32 = 3;
export const PRIM_MOD: i32 = 4;
export const PRIM_EQ: i32 = 5;
export const PRIM_LT: i32 = 6;
export const PRIM_LE: i32 = 7;
export const PRIM_XOR: i32 = 8;

export const EXPR_LIT: i32 = 0;
export const EXPR_VAR: i32 = 1;
export const EXPR_CON: i32 = 2;
export const EXPR_PRIM: i32 = 3;
export const EXPR_APP: i32 = 4;
export const EXPR_LET: i32 = 5;
export const EXPR_CASE: i32 = 6;

export const BIND_THK: i32 = 0;
export const BIND_FUN: i32 = 1;
export const BIND_CON: i32 = 2;

export class StgAlt {
  tag: i32;
  bindFields: i32[];
  body: StgExpr;

  constructor(tag: i32, bindFields: i32[], body: StgExpr) {
    this.tag = tag;
    this.bindFields = bindFields;
    this.body = body;
  }
}

export class StgBind {
  nameId: i32;
  kind: i32; // BIND_THK, BIND_FUN, BIND_CON
  params: i32[]; // for BIND_FUN
  conTag: i32; // for BIND_CON
  conArgs: i32[]; // var nameIds for BIND_CON
  body: StgExpr | null; // for BIND_THK / BIND_FUN

  constructor(
    nameId: i32,
    kind: i32,
    params: i32[],
    conTag: i32,
    conArgs: i32[],
    body: StgExpr | null
  ) {
    this.nameId = nameId;
    this.kind = kind;
    this.params = params;
    this.conTag = conTag;
    this.conArgs = conArgs;
    this.body = body;
  }
}

export class StgExpr {
  kind: i32;
  litVal: i32;
  varId: i32;
  conTag: i32;
  argVars: i32[];
  primOp: i32;
  lhs: StgExpr | null;
  rhs: StgExpr | null;
  fnVar: i32;
  isRec: bool;
  binds: StgBind[];
  body: StgExpr | null;
  scrut: StgExpr | null;
  scrutBind: i32;
  alts: StgAlt[];
  defAlt: StgExpr | null;

  constructor(kind: i32) {
    this.kind = kind;
    this.litVal = 0;
    this.varId = -1;
    this.conTag = 0;
    this.argVars = [];
    this.primOp = 0;
    this.lhs = null;
    this.rhs = null;
    this.fnVar = -1;
    this.isRec = false;
    this.binds = [];
    this.body = null;
    this.scrut = null;
    this.scrutBind = -1;
    this.alts = [];
    this.defAlt = null;
  }
}

export function mkLit(v: i32): StgExpr {
  const e = new StgExpr(EXPR_LIT);
  e.litVal = v;
  return e;
}

export function mkVar(id: i32): StgExpr {
  const e = new StgExpr(EXPR_VAR);
  e.varId = id;
  return e;
}

export function mkCon(tag: i32, args: i32[]): StgExpr {
  const e = new StgExpr(EXPR_CON);
  e.conTag = tag;
  e.argVars = args;
  return e;
}

export function mkPrim(op: i32, lhs: StgExpr, rhs: StgExpr): StgExpr {
  const e = new StgExpr(EXPR_PRIM);
  e.primOp = op;
  e.lhs = lhs;
  e.rhs = rhs;
  return e;
}

export function mkApp(fnVar: i32, args: i32[]): StgExpr {
  const e = new StgExpr(EXPR_APP);
  e.fnVar = fnVar;
  e.argVars = args;
  return e;
}

export function mkLet(isRec: bool, binds: StgBind[], body: StgExpr): StgExpr {
  const e = new StgExpr(EXPR_LET);
  e.isRec = isRec;
  e.binds = binds;
  e.body = body;
  return e;
}

export function mkCase(
  scrut: StgExpr,
  scrutBind: i32,
  alts: StgAlt[],
  defAlt: StgExpr | null
): StgExpr {
  const e = new StgExpr(EXPR_CASE);
  e.scrut = scrut;
  e.scrutBind = scrutBind;
  e.alts = alts;
  e.defAlt = defAlt;
  return e;
}

export function bindThk(nameId: i32, body: StgExpr): StgBind {
  return new StgBind(nameId, BIND_THK, [], 0, [], body);
}

export function bindFun(nameId: i32, params: i32[], body: StgExpr): StgBind {
  return new StgBind(nameId, BIND_FUN, params, 0, [], body);
}

export function bindCon(nameId: i32, conTag: i32, args: i32[]): StgBind {
  return new StgBind(nameId, BIND_CON, [], conTag, args, null);
}
