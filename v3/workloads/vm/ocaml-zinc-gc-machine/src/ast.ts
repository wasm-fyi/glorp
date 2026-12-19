import {
  BIN_ADD,
  BIN_EQ,
  BIN_LT,
  BIN_MUL,
  BIN_SUB,
  BIN_XOR,
  ZOP_ACCESS,
  ZOP_APPLY,
  ZOP_APPTERM,
  ZOP_BINOP,
  ZOP_BRANCH,
  ZOP_BRANCHIFNOT,
  ZOP_CLOSURE,
  ZOP_CONST,
  ZOP_DUP,
  ZOP_GETFIELD,
  ZOP_HALT,
  ZOP_MAKEBLOCK,
  ZOP_POP,
  ZOP_PUSH,
  ZOP_RETURN,
  ZOP_SWAP_ACCU,
  ZOP_TAG_IS,
  ZincChunk,
} from "./zinc_bridge";

export const enum ExprKind {
  Int = 0,
  Var = 1,
  Bin = 2,
  If = 3,
  Let = 4,
  Lam = 5,
  App = 6,
  Block = 7,
  Field = 8,
  TagIs = 9,
}

export class Expr {
  kind: ExprKind;
  a: i32;
  b: i32;
  c: Expr | null;
  d: Expr | null;
  e: Expr | null;

  constructor(
    kind: ExprKind,
    a: i32 = 0,
    b: i32 = 0,
    c: Expr | null = null,
    d: Expr | null = null,
    e: Expr | null = null
  ) {
    this.kind = kind;
    this.a = a;
    this.b = b;
    this.c = c;
    this.d = d;
    this.e = e;
  }
}

export function eInt(v: i32): Expr { return new Expr(ExprKind.Int, v); }
export function eVar(idx: i32): Expr { return new Expr(ExprKind.Var, idx); }
export function eBin(op: i32, l: Expr, r: Expr): Expr { return new Expr(ExprKind.Bin, op, 0, l, r); }
export function eIf(cond: Expr, t: Expr, f: Expr): Expr { return new Expr(ExprKind.If, 0, 0, cond, t, f); }
export function eLet(rhs: Expr, body: Expr): Expr { return new Expr(ExprKind.Let, 0, 0, rhs, body); }
export function eLam(body: Expr): Expr { return new Expr(ExprKind.Lam, 0, 0, body); }
export function eApp(fn: Expr, arg: Expr): Expr { return new Expr(ExprKind.App, 0, 0, fn, arg); }
export function ePair(x: Expr, y: Expr): Expr { return new Expr(ExprKind.Block, 1, 2, x, y); }
export function eField(x: Expr, i: i32): Expr { return new Expr(ExprKind.Field, i, 0, x); }

// Compiles ML Expr tracking lexical variable stack positions in `vars`
export function compileExpr(
  ex: Expr,
  c: ZincChunk,
  sp: i32,
  vars: Array<i32>,
  isTail: bool
): void {
  if (ex.kind == ExprKind.Int) {
    c.emit(ZOP_CONST, ex.a);
  } else if (ex.kind == ExprKind.Var) {
    const varPos = vars[vars.length - 1 - ex.a];
    c.emit(ZOP_DUP, sp - 1 - varPos);
  } else if (ex.kind == ExprKind.Bin) {
    compileExpr(ex.d!, c, sp, vars, false);
    c.emit(ZOP_PUSH);
    compileExpr(ex.c!, c, sp + 1, vars, false);
    c.emit(ZOP_BINOP, ex.a);
  } else if (ex.kind == ExprKind.If) {
    compileExpr(ex.c!, c, sp, vars, false);
    const jElse = c.emit(ZOP_BRANCHIFNOT, 0);
    compileExpr(ex.d!, c, sp, vars, isTail);
    const jEnd = c.emit(ZOP_BRANCH, 0);
    c.patchA(jElse, c.len);
    compileExpr(ex.e!, c, sp, vars, isTail);
    c.patchA(jEnd, c.len);
  } else if (ex.kind == ExprKind.Let) {
    compileExpr(ex.c!, c, sp, vars, false);
    c.emit(ZOP_PUSH);
    vars.push(sp);
    compileExpr(ex.d!, c, sp + 1, vars, isTail);
    vars.pop();
    if (!isTail) c.emit(ZOP_POP, 1);
  } else if (ex.kind == ExprKind.Lam) {
    const ncap = vars.length > 0 ? 1 : 0;
    const jAfter = c.emit(ZOP_BRANCH, 0);
    const bodyPc = c.len;
    const lamVars = new Array<i32>();
    lamVars.push(0); // arg0 is at sp=0 inside lambda
    compileExpr(ex.c!, c, 1, lamVars, true);
    c.emit(ZOP_RETURN, 1);
    c.patchA(jAfter, c.len);
    if (ncap > 0) {
      const topVarPos = vars[vars.length - 1];
      c.emit(ZOP_DUP, sp - 1 - topVarPos);
    }
    c.emit(ZOP_CLOSURE, bodyPc, ncap);
  } else if (ex.kind == ExprKind.App) {
    compileExpr(ex.c!, c, sp, vars, false);
    c.emit(ZOP_PUSH);
    compileExpr(ex.d!, c, sp + 1, vars, false);
    c.emit(ZOP_SWAP_ACCU);
    if (isTail) {
      c.emit(ZOP_APPTERM, 1, sp + 1);
    } else {
      c.emit(ZOP_APPLY, 1);
    }
  } else if (ex.kind == ExprKind.Block) {
    compileExpr(ex.d!, c, sp, vars, false);
    c.emit(ZOP_PUSH);
    compileExpr(ex.c!, c, sp + 1, vars, false);
    c.emit(ZOP_MAKEBLOCK, ex.a, ex.b);
  } else if (ex.kind == ExprKind.Field) {
    compileExpr(ex.c!, c, sp, vars, false);
    c.emit(ZOP_GETFIELD, ex.a);
  } else if (ex.kind == ExprKind.TagIs) {
    compileExpr(ex.c!, c, sp, vars, false);
    c.emit(ZOP_TAG_IS, ex.a);
  }
}

export function buildAstProgram(seed: i32, c: ZincChunk): void {
  const tree = eLet(
    ePair(eInt(seed & 255), eBin(BIN_ADD, eBin(BIN_MUL, eInt(seed & 63), eInt(3)), eInt(7))),
    eLet(
      eBin(BIN_ADD, eField(eVar(0), 0), eField(eVar(0), 1)),
      eLet(
        eLam(eBin(BIN_MUL, eVar(0), eInt(5))),
        eIf(
          eBin(BIN_LT, eVar(1), eInt(200)),
          eApp(eVar(0), eBin(BIN_XOR, eVar(1), eInt(seed))),
          eApp(eVar(0), eBin(BIN_SUB, eVar(1), eInt(17)))
        )
      )
    )
  );
  c.reset();
  const vars = new Array<i32>();
  compileExpr(tree, c, 0, vars, false);
  c.emit(ZOP_HALT);
}
