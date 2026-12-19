// JVM Bytecode Assembler & Compiled Java Class/Interface Benchmark Suite:
//   1. Polymorphic Shape Hierarchy + Computable Interface + CheckCast/InstanceOf + ClassCastException
//   2. Recursive In-Place Quicksort on int[] + Bounds-Checked ArrayIndexOutOfBoundsException Recovery
//   3. OOP Expression AST Evaluator with Multi-Frame ArithmeticException (div-by-zero) Unwinding
//   4. Binary Search Tree with Comparable.compareTo Interface Dispatch + GC Sweep Cycles
//   5. TABLESWITCH Byte-Stream DFA & Hash Processor

import * as op from "./opcodes";
import {
  CLS_ADD_EXPR,
  CLS_AIOOB_EXC,
  CLS_ARITH_EXC,
  CLS_CCE_EXC,
  CLS_CIRCLE,
  CLS_CONST_EXPR,
  CLS_DIV_EXPR,
  CLS_EXPR,
  CLS_IFACE_COMPARABLE,
  CLS_IFACE_COMPUTABLE,
  CLS_IFACE_TRANSFORMABLE,
  CLS_INT_ARRAY,
  CLS_LIST_NODE,
  CLS_MUL_EXPR,
  CLS_NPE_EXC,
  CLS_OBJECT,
  CLS_POLYGON,
  CLS_RECT,
  CLS_REF_ARRAY,
  CLS_RUNTIME_EXC,
  CLS_SHAPE,
  CLS_THROWABLE,
  CLS_TREE_NODE,
  CLS_TRIANGLE,
  addExHandler,
  addInterface,
  advanceCodeCursor,
  codeBuf,
  codeCursor,
  defineClass,
  defineMethod,
  exCursor,
  setConst,
  setITable,
  setVTable,
} from "./classmeta";
import { setClassRefMask } from "./heap";

// Method IDs
export const M_CIRCLE_INIT: i32 = 1;
export const M_CIRCLE_AREA: i32 = 2;
export const M_CIRCLE_COMPUTE: i32 = 3;

export const M_RECT_INIT: i32 = 4;
export const M_RECT_AREA: i32 = 5;
export const M_RECT_COMPUTE: i32 = 6;

export const M_TRI_INIT: i32 = 7;
export const M_TRI_AREA: i32 = 8;
export const M_TRI_COMPUTE: i32 = 9;

export const M_POLY_INIT: i32 = 10;
export const M_POLY_AREA: i32 = 11;
export const M_POLY_COMPUTE: i32 = 12;

export const M_CONST_INIT: i32 = 13;
export const M_CONST_EVAL: i32 = 14;
export const M_ADD_INIT: i32 = 15;
export const M_ADD_EVAL: i32 = 16;
export const M_MUL_INIT: i32 = 17;
export const M_MUL_EVAL: i32 = 18;
export const M_DIV_INIT: i32 = 19;
export const M_DIV_EVAL: i32 = 20;

export const M_NODE_INIT: i32 = 21;
export const M_NODE_COMPARE: i32 = 22;
export const M_BST_INSERT: i32 = 23;
export const M_BST_TRAVERSE: i32 = 24;

export const M_QSORT: i32 = 25;
export const M_BUILD_EXPR: i32 = 26;

// Top-level benchmark entry methods
export const M_BENCH_SHAPES: i32 = 30;
export const M_BENCH_QSORT: i32 = 31;
export const M_BENCH_EXPR_EXC: i32 = 32;
export const M_BENCH_BST_GC: i32 = 33;
export const M_BENCH_DFA_SWITCH: i32 = 34;

// Minimal inline bytecode emitter cursor
let curStart: i32 = 0;
let curPos: i32 = 0;
let curExStart: i32 = 0;
let curExCount: i32 = 0;

function beginMethod(): void {
  curStart = codeCursor;
  curPos = 0;
  curExStart = exCursor;
  curExCount = 0;
}

function emit(b: u8): void {
  store<u8>(codeBuf + <usize>(curStart + curPos), b);
  curPos++;
}
function emitU16(v: i32): void {
  emit(<u8>((v >> 8) & 0xff));
  emit(<u8>(v & 0xff));
}
function emitOp1(o: u8, a: i32): void {
  emit(o);
  emit(<u8>(a & 0xff));
}
function emitOp2(o: u8, a: i32, b: i32): void {
  emit(o);
  emit(<u8>(a & 0xff));
  emit(<u8>(b & 0xff));
}
function emitOpU16(o: u8, a: i32): void {
  emit(o);
  emitU16(a);
}
function emitBranch(o: u8): i32 {
  const pc = curPos;
  emit(o);
  emit(0);
  emit(0);
  return pc;
}
function patchBranch(branchPc: i32, targetPc: i32): void {
  const delta = targetPc - branchPc;
  store<u8>(codeBuf + <usize>(curStart + branchPc + 1), <u8>((delta >> 8) & 0xff));
  store<u8>(codeBuf + <usize>(curStart + branchPc + 2), <u8>(delta & 0xff));
}
function emitGotoTo(targetPc: i32): void {
  const pc = curPos;
  const delta = targetPc - pc;
  emit(op.OP_GOTO);
  emitU16(delta);
}
function addCatch(startPc: i32, endPc: i32, handlerPc: i32, catchCls: i32): void {
  addExHandler(startPc, endPc, handlerPc, catchCls);
  curExCount++;
}
function patchSwitchSlot(swPc: i32, slotPos: i32, tgt: i32): void {
  const d = tgt - swPc;
  store<u8>(codeBuf + <usize>(curStart + slotPos), <u8>((d >> 8) & 0xff));
  store<u8>(codeBuf + <usize>(curStart + slotPos + 1), <u8>(d & 0xff));
}

function endMethod(methodId: i32, ownerCls: i32, maxLocals: i32, argCount: i32): void {
  advanceCodeCursor(curPos);
  defineMethod(methodId, ownerCls, maxLocals, argCount, curStart, curPos, curExStart, curExCount);
}

export function registerClassesAndPrograms(): void {
  // -------------------------------------------------------------------------
  // 1. Nominal Class & Interface Hierarchy
  // -------------------------------------------------------------------------
  defineClass(CLS_OBJECT, -1, 0, 0);
  defineClass(CLS_THROWABLE, CLS_OBJECT, 1, 0);
  defineClass(CLS_RUNTIME_EXC, CLS_THROWABLE, 1, 0);
  defineClass(CLS_ARITH_EXC, CLS_RUNTIME_EXC, 1, 0);
  defineClass(CLS_AIOOB_EXC, CLS_RUNTIME_EXC, 1, 0);
  defineClass(CLS_NPE_EXC, CLS_RUNTIME_EXC, 1, 0);
  defineClass(CLS_CCE_EXC, CLS_RUNTIME_EXC, 1, 0);

  defineClass(CLS_IFACE_COMPUTABLE, CLS_OBJECT, 0, 1);
  defineClass(CLS_IFACE_COMPARABLE, CLS_OBJECT, 0, 1);
  defineClass(CLS_IFACE_TRANSFORMABLE, CLS_OBJECT, 0, 1);

  defineClass(CLS_INT_ARRAY, CLS_OBJECT, 0, 0);
  defineClass(CLS_REF_ARRAY, CLS_OBJECT, 0, 0);

  // Shapes: vtable[0] = area(), itable[0] = Computable.compute(int)
  defineClass(CLS_SHAPE, CLS_OBJECT, 1, 0);
  addInterface(CLS_SHAPE, 0, CLS_IFACE_COMPUTABLE);

  defineClass(CLS_CIRCLE, CLS_SHAPE, 2, 0); // f0=tag, f1=r
  setVTable(CLS_CIRCLE, 0, M_CIRCLE_AREA);
  setITable(CLS_CIRCLE, 0, M_CIRCLE_COMPUTE);

  defineClass(CLS_RECT, CLS_SHAPE, 3, 0); // f0=tag, f1=w, f2=h
  setVTable(CLS_RECT, 0, M_RECT_AREA);
  setITable(CLS_RECT, 0, M_RECT_COMPUTE);

  defineClass(CLS_TRIANGLE, CLS_SHAPE, 3, 0); // f0=tag, f1=base, f2=height
  setVTable(CLS_TRIANGLE, 0, M_TRI_AREA);
  setITable(CLS_TRIANGLE, 0, M_TRI_COMPUTE);

  defineClass(CLS_POLYGON, CLS_SHAPE, 3, 0); // f0=tag, f1=sides, f2=sideLen
  addInterface(CLS_POLYGON, 1, CLS_IFACE_TRANSFORMABLE);
  setVTable(CLS_POLYGON, 0, M_POLY_AREA);
  setITable(CLS_POLYGON, 0, M_POLY_COMPUTE);

  // Expression AST: vtable[0] = eval(int x)
  defineClass(CLS_EXPR, CLS_OBJECT, 0, 0);
  addInterface(CLS_EXPR, 0, CLS_IFACE_COMPUTABLE);

  defineClass(CLS_CONST_EXPR, CLS_EXPR, 1, 0); // f0=val
  setVTable(CLS_CONST_EXPR, 0, M_CONST_EVAL);
  setITable(CLS_CONST_EXPR, 0, M_CONST_EVAL);

  defineClass(CLS_ADD_EXPR, CLS_EXPR, 2, 0); // f0=lhs(ref), f1=rhs(ref)
  setClassRefMask(CLS_ADD_EXPR, 0b11);
  setVTable(CLS_ADD_EXPR, 0, M_ADD_EVAL);
  setITable(CLS_ADD_EXPR, 0, M_ADD_EVAL);

  defineClass(CLS_MUL_EXPR, CLS_EXPR, 2, 0); // f0=lhs(ref), f1=rhs(ref)
  setClassRefMask(CLS_MUL_EXPR, 0b11);
  setVTable(CLS_MUL_EXPR, 0, M_MUL_EVAL);
  setITable(CLS_MUL_EXPR, 0, M_MUL_EVAL);

  defineClass(CLS_DIV_EXPR, CLS_EXPR, 2, 0); // f0=lhs(ref), f1=rhs(ref)
  setClassRefMask(CLS_DIV_EXPR, 0b11);
  setVTable(CLS_DIV_EXPR, 0, M_DIV_EVAL);
  setITable(CLS_DIV_EXPR, 0, M_DIV_EVAL);

  // TreeNode: f0=key(int), f1=val(int), f2=left(ref), f3=right(ref); implements Comparable
  defineClass(CLS_TREE_NODE, CLS_OBJECT, 4, 0);
  setClassRefMask(CLS_TREE_NODE, 0b1100);
  addInterface(CLS_TREE_NODE, 0, CLS_IFACE_COMPARABLE);
  setITable(CLS_TREE_NODE, 1, M_NODE_COMPARE);

  defineClass(CLS_LIST_NODE, CLS_OBJECT, 2, 0);
  setClassRefMask(CLS_LIST_NODE, 0b10);

  // Constant pool values
  setConst(0, 1103515245); // LCG multiplier
  setConst(1, 12345);      // LCG increment
  setConst(2, 0x7fffffff); // LCG mask
  setConst(3, 16777619);   // FNV prime
  setConst(4, -2128831035); // FNV offset

  // -------------------------------------------------------------------------
  // 2. Shape Methods
  // -------------------------------------------------------------------------
  // Circle.<init>(this, r): this.f0 = 1; this.f1 = r;
  beginMethod();
  emit(op.OP_ALOAD_0); emit(op.OP_ICONST_1); emitOpU16(op.OP_PUTFIELD, 0);
  emit(op.OP_ALOAD_0); emit(op.OP_ILOAD_1); emitOpU16(op.OP_PUTFIELD, 1);
  emit(op.OP_RETURN);
  endMethod(M_CIRCLE_INIT, CLS_CIRCLE, 2, 2);

  // Circle.area(this): return (314 * r * r) / 100
  beginMethod();
  emit(op.OP_SIPUSH); emitU16(314);
  emit(op.OP_ALOAD_0); emitOpU16(op.OP_GETFIELD, 1);
  emit(op.OP_DUP); emit(op.OP_IMUL);
  emit(op.OP_IMUL);
  emitOp1(op.OP_BIPUSH, 100); emit(op.OP_IDIV);
  emit(op.OP_IRETURN);
  endMethod(M_CIRCLE_AREA, CLS_CIRCLE, 1, 1);

  // Circle.compute(this, scale): return this.area() * scale + r * 7
  beginMethod();
  emit(op.OP_ALOAD_0); emitOp2(op.OP_INVOKEVIRTUAL, 0, 1);
  emit(op.OP_ILOAD_1); emit(op.OP_IMUL);
  emit(op.OP_ALOAD_0); emitOpU16(op.OP_GETFIELD, 1);
  emitOp1(op.OP_BIPUSH, 7); emit(op.OP_IMUL);
  emit(op.OP_IADD); emit(op.OP_IRETURN);
  endMethod(M_CIRCLE_COMPUTE, CLS_CIRCLE, 2, 2);

  // Rect.<init>(this, w, h)
  beginMethod();
  emit(op.OP_ALOAD_0); emit(op.OP_ICONST_2); emitOpU16(op.OP_PUTFIELD, 0);
  emit(op.OP_ALOAD_0); emit(op.OP_ILOAD_1); emitOpU16(op.OP_PUTFIELD, 1);
  emit(op.OP_ALOAD_0); emit(op.OP_ILOAD_2); emitOpU16(op.OP_PUTFIELD, 2);
  emit(op.OP_RETURN);
  endMethod(M_RECT_INIT, CLS_RECT, 3, 3);

  // Rect.area(this): return w * h
  beginMethod();
  emit(op.OP_ALOAD_0); emitOpU16(op.OP_GETFIELD, 1);
  emit(op.OP_ALOAD_0); emitOpU16(op.OP_GETFIELD, 2);
  emit(op.OP_IMUL); emit(op.OP_IRETURN);
  endMethod(M_RECT_AREA, CLS_RECT, 1, 1);

  // Rect.compute(this, scale): return this.area() * scale + (w + h) * 2
  beginMethod();
  emit(op.OP_ALOAD_0); emitOp2(op.OP_INVOKEVIRTUAL, 0, 1);
  emit(op.OP_ILOAD_1); emit(op.OP_IMUL);
  emit(op.OP_ALOAD_0); emitOpU16(op.OP_GETFIELD, 1);
  emit(op.OP_ALOAD_0); emitOpU16(op.OP_GETFIELD, 2);
  emit(op.OP_IADD); emit(op.OP_ICONST_2); emit(op.OP_IMUL);
  emit(op.OP_IADD); emit(op.OP_IRETURN);
  endMethod(M_RECT_COMPUTE, CLS_RECT, 2, 2);

  // Triangle.<init>(this, b, h)
  beginMethod();
  emit(op.OP_ALOAD_0); emit(op.OP_ICONST_3); emitOpU16(op.OP_PUTFIELD, 0);
  emit(op.OP_ALOAD_0); emit(op.OP_ILOAD_1); emitOpU16(op.OP_PUTFIELD, 1);
  emit(op.OP_ALOAD_0); emit(op.OP_ILOAD_2); emitOpU16(op.OP_PUTFIELD, 2);
  emit(op.OP_RETURN);
  endMethod(M_TRI_INIT, CLS_TRIANGLE, 3, 3);

  // Triangle.area(this): return (b * h) >> 1
  beginMethod();
  emit(op.OP_ALOAD_0); emitOpU16(op.OP_GETFIELD, 1);
  emit(op.OP_ALOAD_0); emitOpU16(op.OP_GETFIELD, 2);
  emit(op.OP_IMUL); emit(op.OP_ICONST_1); emit(op.OP_ISHR);
  emit(op.OP_IRETURN);
  endMethod(M_TRI_AREA, CLS_TRIANGLE, 1, 1);

  // Triangle.compute(this, scale): return this.area() * scale + b ^ h
  beginMethod();
  emit(op.OP_ALOAD_0); emitOp2(op.OP_INVOKEVIRTUAL, 0, 1);
  emit(op.OP_ILOAD_1); emit(op.OP_IMUL);
  emit(op.OP_ALOAD_0); emitOpU16(op.OP_GETFIELD, 1);
  emit(op.OP_ALOAD_0); emitOpU16(op.OP_GETFIELD, 2);
  emit(op.OP_IXOR); emit(op.OP_IADD); emit(op.OP_IRETURN);
  endMethod(M_TRI_COMPUTE, CLS_TRIANGLE, 2, 2);

  // Polygon.<init>(this, sides, sideLen)
  beginMethod();
  emit(op.OP_ALOAD_0); emit(op.OP_ICONST_4); emitOpU16(op.OP_PUTFIELD, 0);
  emit(op.OP_ALOAD_0); emit(op.OP_ILOAD_1); emitOpU16(op.OP_PUTFIELD, 1);
  emit(op.OP_ALOAD_0); emit(op.OP_ILOAD_2); emitOpU16(op.OP_PUTFIELD, 2);
  emit(op.OP_RETURN);
  endMethod(M_POLY_INIT, CLS_POLYGON, 3, 3);

  // Polygon.area(this): return (sides * sideLen * sideLen) / 4
  beginMethod();
  emit(op.OP_ALOAD_0); emitOpU16(op.OP_GETFIELD, 1);
  emit(op.OP_ALOAD_0); emitOpU16(op.OP_GETFIELD, 2);
  emit(op.OP_DUP); emit(op.OP_IMUL); emit(op.OP_IMUL);
  emit(op.OP_ICONST_2); emit(op.OP_ISHR); emit(op.OP_IRETURN);
  endMethod(M_POLY_AREA, CLS_POLYGON, 1, 1);

  // Polygon.compute(this, scale): return this.area() * scale + sides * sideLen
  beginMethod();
  emit(op.OP_ALOAD_0); emitOp2(op.OP_INVOKEVIRTUAL, 0, 1);
  emit(op.OP_ILOAD_1); emit(op.OP_IMUL);
  emit(op.OP_ALOAD_0); emitOpU16(op.OP_GETFIELD, 1);
  emit(op.OP_ALOAD_0); emitOpU16(op.OP_GETFIELD, 2);
  emit(op.OP_IMUL); emit(op.OP_IADD); emit(op.OP_IRETURN);
  endMethod(M_POLY_COMPUTE, CLS_POLYGON, 2, 2);

  // -------------------------------------------------------------------------
  // 3. Expression AST Methods (with ArithmeticException on DivExpr)
  // -------------------------------------------------------------------------
  // ConstExpr.<init>(this, v)
  beginMethod();
  emit(op.OP_ALOAD_0); emit(op.OP_ILOAD_1); emitOpU16(op.OP_PUTFIELD, 0);
  emit(op.OP_RETURN);
  endMethod(M_CONST_INIT, CLS_CONST_EXPR, 2, 2);

  // ConstExpr.eval(this, x): return this.v + x
  beginMethod();
  emit(op.OP_ALOAD_0); emitOpU16(op.OP_GETFIELD, 0);
  emit(op.OP_ILOAD_1); emit(op.OP_IADD); emit(op.OP_IRETURN);
  endMethod(M_CONST_EVAL, CLS_CONST_EXPR, 2, 2);

  // Binary Expr constructors (Add, Mul, Div)
  for (let k: i32 = 0; k < 3; k++) {
    const mid = k == 0 ? M_ADD_INIT : (k == 1 ? M_MUL_INIT : M_DIV_INIT);
    const cid = k == 0 ? CLS_ADD_EXPR : (k == 1 ? CLS_MUL_EXPR : CLS_DIV_EXPR);
    beginMethod();
    emit(op.OP_ALOAD_0); emit(op.OP_ALOAD_1); emitOpU16(op.OP_PUTFIELD, 0);
    emit(op.OP_ALOAD_0); emit(op.OP_ALOAD_2); emitOpU16(op.OP_PUTFIELD, 1);
    emit(op.OP_RETURN);
    endMethod(mid, cid, 3, 3);
  }

  // AddExpr.eval(this, x): lhs.eval(x) + rhs.eval(x)
  beginMethod();
  emit(op.OP_ALOAD_0); emitOpU16(op.OP_GETFIELD, 0); emit(op.OP_ILOAD_1); emitOp2(op.OP_INVOKEVIRTUAL, 0, 2);
  emit(op.OP_ALOAD_0); emitOpU16(op.OP_GETFIELD, 1); emit(op.OP_ILOAD_1); emitOp2(op.OP_INVOKEVIRTUAL, 0, 2);
  emit(op.OP_IADD); emit(op.OP_IRETURN);
  endMethod(M_ADD_EVAL, CLS_ADD_EXPR, 2, 2);

  // MulExpr.eval(this, x): lhs.eval(x) * rhs.eval(x)
  beginMethod();
  emit(op.OP_ALOAD_0); emitOpU16(op.OP_GETFIELD, 0); emit(op.OP_ILOAD_1); emitOp2(op.OP_INVOKEVIRTUAL, 0, 2);
  emit(op.OP_ALOAD_0); emitOpU16(op.OP_GETFIELD, 1); emit(op.OP_ILOAD_1); emitOp2(op.OP_INVOKEVIRTUAL, 0, 2);
  emit(op.OP_IMUL); emit(op.OP_IRETURN);
  endMethod(M_MUL_EVAL, CLS_MUL_EXPR, 2, 2);

  // DivExpr.eval(this, x): lhs.eval(x) / rhs.eval(x)  <-- throws ArithmeticException if rhs==0!
  beginMethod();
  emit(op.OP_ALOAD_0); emitOpU16(op.OP_GETFIELD, 0); emit(op.OP_ILOAD_1); emitOp2(op.OP_INVOKEVIRTUAL, 0, 2);
  emit(op.OP_ALOAD_0); emitOpU16(op.OP_GETFIELD, 1); emit(op.OP_ILOAD_1); emitOp2(op.OP_INVOKEVIRTUAL, 0, 2);
  emit(op.OP_IDIV); emit(op.OP_IRETURN);
  endMethod(M_DIV_EVAL, CLS_DIV_EXPR, 2, 2);

  // static buildExpr(depth, seed): Expr
  // locals: 0=depth, 1=seed, 2=lhs, 3=rhs, 4=obj
  beginMethod();
  emit(op.OP_ILOAD_0);
  const bNotBase = emitBranch(op.OP_IFGT);
  // Base: new ConstExpr((seed % 9) - 4)
  emitOpU16(op.OP_NEW, CLS_CONST_EXPR);
  emit(op.OP_DUP);
  emit(op.OP_ILOAD_1); emitOp1(op.OP_BIPUSH, 9); emit(op.OP_IREM); emit(op.OP_ICONST_4); emit(op.OP_ISUB);
  emitOpU16(op.OP_INVOKESPECIAL, M_CONST_INIT);
  emit(op.OP_ARETURN);
  patchBranch(bNotBase, curPos);
  // lhs = buildExpr(depth - 1, seed * 3 + 1)
  emit(op.OP_ILOAD_0); emit(op.OP_ICONST_1); emit(op.OP_ISUB);
  emit(op.OP_ILOAD_1); emit(op.OP_ICONST_3); emit(op.OP_IMUL); emit(op.OP_ICONST_1); emit(op.OP_IADD);
  emitOpU16(op.OP_INVOKESTATIC, M_BUILD_EXPR);
  emit(op.OP_ASTORE_2);
  // rhs = buildExpr(depth - 1, seed * 5 + 2)
  emit(op.OP_ILOAD_0); emit(op.OP_ICONST_1); emit(op.OP_ISUB);
  emit(op.OP_ILOAD_1); emit(op.OP_ICONST_5); emit(op.OP_IMUL); emit(op.OP_ICONST_2); emit(op.OP_IADD);
  emitOpU16(op.OP_INVOKESTATIC, M_BUILD_EXPR);
  emit(op.OP_ASTORE_3);
  // switch (seed & 3): 0,1->Add, 2->Mul, 3->Div
  emit(op.OP_ILOAD_1); emit(op.OP_ICONST_3); emit(op.OP_IAND);
  emit(op.OP_ICONST_3);
  const bNotDiv = emitBranch(op.OP_IF_ICMPNE);
  emitOpU16(op.OP_NEW, CLS_DIV_EXPR); emit(op.OP_DUP); emit(op.OP_ALOAD_2); emit(op.OP_ALOAD_3);
  emitOpU16(op.OP_INVOKESPECIAL, M_DIV_INIT); emit(op.OP_ARETURN);
  patchBranch(bNotDiv, curPos);
  emit(op.OP_ILOAD_1); emit(op.OP_ICONST_3); emit(op.OP_IAND);
  emit(op.OP_ICONST_2);
  const bNotMul = emitBranch(op.OP_IF_ICMPNE);
  emitOpU16(op.OP_NEW, CLS_MUL_EXPR); emit(op.OP_DUP); emit(op.OP_ALOAD_2); emit(op.OP_ALOAD_3);
  emitOpU16(op.OP_INVOKESPECIAL, M_MUL_INIT); emit(op.OP_ARETURN);
  patchBranch(bNotMul, curPos);
  emitOpU16(op.OP_NEW, CLS_ADD_EXPR); emit(op.OP_DUP); emit(op.OP_ALOAD_2); emit(op.OP_ALOAD_3);
  emitOpU16(op.OP_INVOKESPECIAL, M_ADD_INIT); emit(op.OP_ARETURN);
  endMethod(M_BUILD_EXPR, CLS_EXPR, 5, 2);

  // -------------------------------------------------------------------------
  // 4. BST TreeNode & Comparable Methods
  // -------------------------------------------------------------------------
  // TreeNode.<init>(this, key, val)
  beginMethod();
  emit(op.OP_ALOAD_0); emit(op.OP_ILOAD_1); emitOpU16(op.OP_PUTFIELD, 0);
  emit(op.OP_ALOAD_0); emit(op.OP_ILOAD_2); emitOpU16(op.OP_PUTFIELD, 1);
  emit(op.OP_RETURN);
  endMethod(M_NODE_INIT, CLS_TREE_NODE, 3, 3);

  // TreeNode.compareTo(this, other): return this.key - ((TreeNode)other).key
  beginMethod();
  emit(op.OP_ALOAD_1); emitOpU16(op.OP_CHECKCAST, CLS_TREE_NODE);
  emitOpU16(op.OP_GETFIELD, 0);
  emit(op.OP_ALOAD_0); emitOpU16(op.OP_GETFIELD, 0);
  emit(op.OP_SWAP); emit(op.OP_ISUB);
  emit(op.OP_IRETURN);
  endMethod(M_NODE_COMPARE, CLS_TREE_NODE, 2, 2);

  // static bstInsert(root, node): TreeNode  (uses INVOKEINTERFACE Comparable.compareTo!)
  // locals: 0=root, 1=node, 2=cmp
  beginMethod();
  emit(op.OP_ALOAD_0);
  const bRootNonNull = emitBranch(op.OP_IFNONNULL);
  emit(op.OP_ALOAD_1); emit(op.OP_ARETURN);
  patchBranch(bRootNonNull, curPos);
  // cmp = node.compareTo(root) via INVOKEINTERFACE (iface=COMPARABLE, islot=1, argc=2)
  emit(op.OP_ALOAD_1); emit(op.OP_ALOAD_0);
  emit(op.OP_INVOKEINTERFACE); emit(<u8>CLS_IFACE_COMPARABLE); emit(1); emit(2);
  emit(op.OP_ISTORE_2);
  emit(op.OP_ILOAD_2);
  const bGe0 = emitBranch(op.OP_IFGE);
  // root.left = bstInsert(root.left, node)
  emit(op.OP_ALOAD_0);
  emit(op.OP_ALOAD_0); emitOpU16(op.OP_GETFIELD, 2);
  emit(op.OP_ALOAD_1); emitOpU16(op.OP_INVOKESTATIC, M_BST_INSERT);
  emitOpU16(op.OP_PUTFIELD, 2);
  emit(op.OP_ALOAD_0); emit(op.OP_ARETURN);
  patchBranch(bGe0, curPos);
  emit(op.OP_ILOAD_2);
  const bGt0 = emitBranch(op.OP_IFGT);
  // duplicate key: root.val += node.val
  emit(op.OP_ALOAD_0);
  emit(op.OP_ALOAD_0); emitOpU16(op.OP_GETFIELD, 1);
  emit(op.OP_ALOAD_1); emitOpU16(op.OP_GETFIELD, 1);
  emit(op.OP_IADD); emitOpU16(op.OP_PUTFIELD, 1);
  emit(op.OP_ALOAD_0); emit(op.OP_ARETURN);
  patchBranch(bGt0, curPos);
  // root.right = bstInsert(root.right, node)
  emit(op.OP_ALOAD_0);
  emit(op.OP_ALOAD_0); emitOpU16(op.OP_GETFIELD, 3);
  emit(op.OP_ALOAD_1); emitOpU16(op.OP_INVOKESTATIC, M_BST_INSERT);
  emitOpU16(op.OP_PUTFIELD, 3);
  emit(op.OP_ALOAD_0); emit(op.OP_ARETURN);
  endMethod(M_BST_INSERT, CLS_TREE_NODE, 3, 2);

  // static bstTraverse(node, depth): int  (recursive weighted in-order checksum)
  beginMethod();
  emit(op.OP_ALOAD_0);
  const bNonNull = emitBranch(op.OP_IFNONNULL);
  emit(op.OP_ICONST_0); emit(op.OP_IRETURN);
  patchBranch(bNonNull, curPos);
  // left = bstTraverse(node.left, depth + 1)
  emit(op.OP_ALOAD_0); emitOpU16(op.OP_GETFIELD, 2);
  emit(op.OP_ILOAD_1); emit(op.OP_ICONST_1); emit(op.OP_IADD);
  emitOpU16(op.OP_INVOKESTATIC, M_BST_TRAVERSE);
  // + (node.key * 7 + node.val * (depth + 1))
  emit(op.OP_ALOAD_0); emitOpU16(op.OP_GETFIELD, 0); emitOp1(op.OP_BIPUSH, 7); emit(op.OP_IMUL);
  emit(op.OP_ALOAD_0); emitOpU16(op.OP_GETFIELD, 1);
  emit(op.OP_ILOAD_1); emit(op.OP_ICONST_1); emit(op.OP_IADD); emit(op.OP_IMUL);
  emit(op.OP_IADD); emit(op.OP_IADD);
  // + right = bstTraverse(node.right, depth + 1)
  emit(op.OP_ALOAD_0); emitOpU16(op.OP_GETFIELD, 3);
  emit(op.OP_ILOAD_1); emit(op.OP_ICONST_1); emit(op.OP_IADD);
  emitOpU16(op.OP_INVOKESTATIC, M_BST_TRAVERSE);
  emit(op.OP_IADD); emit(op.OP_IRETURN);
  endMethod(M_BST_TRAVERSE, CLS_TREE_NODE, 2, 2);

  // -------------------------------------------------------------------------
  // 5. Recursive Quicksort(int[] arr, int lo, int hi)
  // locals: 0=arr, 1=lo, 2=hi, 3=pivot, 4=i, 5=j, 6=tmp
  // -------------------------------------------------------------------------
  beginMethod();
  emit(op.OP_ILOAD_1); emit(op.OP_ILOAD_2);
  const bDone = emitBranch(op.OP_IF_ICMPGE);
  // pivot = arr[(lo + hi) >> 1]
  emit(op.OP_ALOAD_0);
  emit(op.OP_ILOAD_1); emit(op.OP_ILOAD_2); emit(op.OP_IADD); emit(op.OP_ICONST_1); emit(op.OP_ISHR);
  emit(op.OP_IALOAD); emit(op.OP_ISTORE_3);
  // i = lo; j = hi;
  emit(op.OP_ILOAD_1); emitOp1(op.OP_ISTORE, 4);
  emit(op.OP_ILOAD_2); emitOp1(op.OP_ISTORE, 5);
  const loopTop = curPos;
  emitOp1(op.OP_ILOAD, 4); emitOp1(op.OP_ILOAD, 5);
  const bPartDone = emitBranch(op.OP_IF_ICMPGT);
  // while (arr[i] < pivot) i++;
  const w1 = curPos;
  emit(op.OP_ALOAD_0); emitOp1(op.OP_ILOAD, 4); emit(op.OP_IALOAD); emit(op.OP_ILOAD_3);
  const bW1End = emitBranch(op.OP_IF_ICMPGE);
  emitOp2(op.OP_IINC, 4, 1);
  emitGotoTo(w1);
  patchBranch(bW1End, curPos);
  // while (arr[j] > pivot) j--;
  const w2 = curPos;
  emit(op.OP_ALOAD_0); emitOp1(op.OP_ILOAD, 5); emit(op.OP_IALOAD); emit(op.OP_ILOAD_3);
  const bW2End = emitBranch(op.OP_IF_ICMPLE);
  emitOp2(op.OP_IINC, 5, -1);
  emitGotoTo(w2);
  patchBranch(bW2End, curPos);
  // if (i <= j) swap(arr[i], arr[j]); i++; j--;
  emitOp1(op.OP_ILOAD, 4); emitOp1(op.OP_ILOAD, 5);
  const bNoSwap = emitBranch(op.OP_IF_ICMPGT);
  emit(op.OP_ALOAD_0); emitOp1(op.OP_ILOAD, 4); emit(op.OP_IALOAD); emitOp1(op.OP_ISTORE, 6);
  emit(op.OP_ALOAD_0); emitOp1(op.OP_ILOAD, 4);
  emit(op.OP_ALOAD_0); emitOp1(op.OP_ILOAD, 5); emit(op.OP_IALOAD); emit(op.OP_IASTORE);
  emit(op.OP_ALOAD_0); emitOp1(op.OP_ILOAD, 5); emitOp1(op.OP_ILOAD, 6); emit(op.OP_IASTORE);
  emitOp2(op.OP_IINC, 4, 1);
  emitOp2(op.OP_IINC, 5, -1);
  patchBranch(bNoSwap, curPos);
  emitGotoTo(loopTop);
  patchBranch(bPartDone, curPos);
  // if (lo < j) qsort(arr, lo, j)
  emit(op.OP_ILOAD_1); emitOp1(op.OP_ILOAD, 5);
  const bSkipL = emitBranch(op.OP_IF_ICMPGE);
  emit(op.OP_ALOAD_0); emit(op.OP_ILOAD_1); emitOp1(op.OP_ILOAD, 5);
  emitOpU16(op.OP_INVOKESTATIC, M_QSORT);
  patchBranch(bSkipL, curPos);
  // if (i < hi) qsort(arr, i, hi)
  emitOp1(op.OP_ILOAD, 4); emit(op.OP_ILOAD_2);
  const bSkipR = emitBranch(op.OP_IF_ICMPGE);
  emit(op.OP_ALOAD_0); emitOp1(op.OP_ILOAD, 4); emit(op.OP_ILOAD_2);
  emitOpU16(op.OP_INVOKESTATIC, M_QSORT);
  patchBranch(bSkipR, curPos);
  patchBranch(bDone, curPos);
  emit(op.OP_RETURN);
  endMethod(M_QSORT, CLS_OBJECT, 7, 3);

  // -------------------------------------------------------------------------
  // Workload 1: M_BENCH_SHAPES(count) -> Polymorphic Dispatch, InstanceOf, CheckCast & CCE
  // locals: 0=count, 1=arr, 2=i, 3=acc, 4=obj, 5=kind
  // -------------------------------------------------------------------------
  beginMethod();
  emit(op.OP_ILOAD_0); emitOpU16(op.OP_ANEWARRAY, CLS_SHAPE); emit(op.OP_ASTORE_1);
  emit(op.OP_ICONST_0); emit(op.OP_ISTORE_2);
  const sBuildLoop = curPos;
  emit(op.OP_ILOAD_2); emit(op.OP_ILOAD_0);
  const bBuildEnd = emitBranch(op.OP_IF_ICMPGE);
  emit(op.OP_ILOAD_2); emit(op.OP_ICONST_3); emit(op.OP_IAND); emitOp1(op.OP_ISTORE, 5);
  // kind 0 -> Circle
  emitOp1(op.OP_ILOAD, 5);
  const bNot0 = emitBranch(op.OP_IFNE);
  emitOpU16(op.OP_NEW, CLS_CIRCLE); emit(op.OP_DUP);
  emit(op.OP_ILOAD_2); emitOp1(op.OP_BIPUSH, 17); emit(op.OP_IREM); emit(op.OP_ICONST_3); emit(op.OP_IADD);
  emitOpU16(op.OP_INVOKESPECIAL, M_CIRCLE_INIT);
  emitOp1(op.OP_ASTORE, 4);
  const bStore0 = emitBranch(op.OP_GOTO);
  patchBranch(bNot0, curPos);
  // kind 1 -> Rect
  emitOp1(op.OP_ILOAD, 5); emit(op.OP_ICONST_1);
  const bNot1 = emitBranch(op.OP_IF_ICMPNE);
  emitOpU16(op.OP_NEW, CLS_RECT); emit(op.OP_DUP);
  emit(op.OP_ILOAD_2); emitOp1(op.OP_BIPUSH, 13); emit(op.OP_IREM); emit(op.OP_ICONST_2); emit(op.OP_IADD);
  emit(op.OP_ILOAD_2); emitOp1(op.OP_BIPUSH, 11); emit(op.OP_IREM); emit(op.OP_ICONST_4); emit(op.OP_IADD);
  emitOpU16(op.OP_INVOKESPECIAL, M_RECT_INIT);
  emitOp1(op.OP_ASTORE, 4);
  const bStore1 = emitBranch(op.OP_GOTO);
  patchBranch(bNot1, curPos);
  // kind 2 -> Triangle
  emitOp1(op.OP_ILOAD, 5); emit(op.OP_ICONST_2);
  const bNot2 = emitBranch(op.OP_IF_ICMPNE);
  emitOpU16(op.OP_NEW, CLS_TRIANGLE); emit(op.OP_DUP);
  emit(op.OP_ILOAD_2); emitOp1(op.OP_BIPUSH, 19); emit(op.OP_IREM); emit(op.OP_ICONST_5); emit(op.OP_IADD);
  emit(op.OP_ILOAD_2); emitOp1(op.OP_BIPUSH, 7); emit(op.OP_IREM); emit(op.OP_ICONST_3); emit(op.OP_IADD);
  emitOpU16(op.OP_INVOKESPECIAL, M_TRI_INIT);
  emitOp1(op.OP_ASTORE, 4);
  const bStore2 = emitBranch(op.OP_GOTO);
  patchBranch(bNot2, curPos);
  // kind 3 -> Polygon
  emitOpU16(op.OP_NEW, CLS_POLYGON); emit(op.OP_DUP);
  emit(op.OP_ILOAD_2); emit(op.OP_ICONST_5); emit(op.OP_IREM); emit(op.OP_ICONST_5); emit(op.OP_IADD);
  emit(op.OP_ILOAD_2); emitOp1(op.OP_BIPUSH, 9); emit(op.OP_IREM); emit(op.OP_ICONST_2); emit(op.OP_IADD);
  emitOpU16(op.OP_INVOKESPECIAL, M_POLY_INIT);
  emitOp1(op.OP_ASTORE, 4);
  patchBranch(bStore0, curPos);
  patchBranch(bStore1, curPos);
  patchBranch(bStore2, curPos);
  // arr[i] = obj; i++
  emit(op.OP_ALOAD_1); emit(op.OP_ILOAD_2); emitOp1(op.OP_ALOAD, 4); emit(op.OP_AASTORE);
  emitOp2(op.OP_IINC, 2, 1);
  emitGotoTo(sBuildLoop);
  patchBranch(bBuildEnd, curPos);

  // Dispatch loop: virtual area(), interface Computable.compute(), instanceof, checkcast + CCE try/catch
  emit(op.OP_ICONST_0); emit(op.OP_ISTORE_3); // acc = 0
  emit(op.OP_ICONST_0); emit(op.OP_ISTORE_2); // i = 0
  const sDispLoop = curPos;
  emit(op.OP_ILOAD_2); emit(op.OP_ALOAD_1); emit(op.OP_ARRAYLENGTH);
  const bDispEnd = emitBranch(op.OP_IF_ICMPGE);
  emit(op.OP_ALOAD_1); emit(op.OP_ILOAD_2); emit(op.OP_AALOAD); emitOp1(op.OP_ASTORE, 4);
  // acc = acc * 31 + obj.area() + ((Computable)obj).compute((i & 7) + 1)
  emit(op.OP_ILOAD_3); emitOp1(op.OP_BIPUSH, 31); emit(op.OP_IMUL);
  emitOp1(op.OP_ALOAD, 4); emitOp2(op.OP_INVOKEVIRTUAL, 0, 1); emit(op.OP_IADD);
  emitOp1(op.OP_ALOAD, 4);
  emit(op.OP_ILOAD_2); emitOp1(op.OP_BIPUSH, 7); emit(op.OP_IAND); emit(op.OP_ICONST_1); emit(op.OP_IADD);
  emit(op.OP_INVOKEINTERFACE); emit(<u8>CLS_IFACE_COMPUTABLE); emit(0); emit(2);
  emit(op.OP_IADD);
  // Add instanceof Transformable bonus (true only for Polygon!)
  emitOp1(op.OP_ALOAD, 4); emitOpU16(op.OP_INSTANCEOF, CLS_IFACE_TRANSFORMABLE);
  emitOp1(op.OP_BIPUSH, 17); emit(op.OP_IMUL); emit(op.OP_IADD);
  emit(op.OP_ISTORE_3);

  // Exercise checked downcast with try/catch (ClassCastException)
  const tryCastStart = curPos;
  emitOp1(op.OP_ALOAD, 4);
  emitOpU16(op.OP_CHECKCAST, CLS_CIRCLE);
  emitOpU16(op.OP_GETFIELD, 1); // circle radius
  emit(op.OP_ILOAD_3); emit(op.OP_IADD); emit(op.OP_ISTORE_3);
  const tryCastEnd = curPos;
  const bAfterCatch = emitBranch(op.OP_GOTO);
  const catchCastPc = curPos;
  emit(op.OP_POP); // discard ClassCastException ref
  emit(op.OP_ILOAD_3); emitOp1(op.OP_BIPUSH, 13); emit(op.OP_IXOR); emit(op.OP_ISTORE_3);
  patchBranch(bAfterCatch, curPos);
  addCatch(tryCastStart, tryCastEnd, catchCastPc, CLS_CCE_EXC);

  emitOp2(op.OP_IINC, 2, 1);
  emitGotoTo(sDispLoop);
  patchBranch(bDispEnd, curPos);
  emit(op.OP_ILOAD_3); emit(op.OP_IRETURN);
  endMethod(M_BENCH_SHAPES, CLS_OBJECT, 6, 1);

  // -------------------------------------------------------------------------
  // Workload 2: M_BENCH_QSORT(len) -> int[] Quicksort + AIOOBE Catch Recovery
  // locals: 0=len, 1=arr, 2=i, 3=seed, 4=acc
  // -------------------------------------------------------------------------
  beginMethod();
  emit(op.OP_ILOAD_0); emit(op.OP_NEWARRAY); emit(op.OP_ASTORE_1);
  emit(op.OP_SIPUSH); emitU16(1337); emit(op.OP_ISTORE_3);
  emit(op.OP_ICONST_0); emit(op.OP_ISTORE_2);
  const qFill = curPos;
  emit(op.OP_ILOAD_2); emit(op.OP_ILOAD_0);
  const bQFillEnd = emitBranch(op.OP_IF_ICMPGE);
  // seed = (seed * 1103515245 + 12345) & 0x7fffffff
  emit(op.OP_ILOAD_3); emitOp1(op.OP_LDC, 0); emit(op.OP_IMUL);
  emitOp1(op.OP_LDC, 1); emit(op.OP_IADD);
  emitOp1(op.OP_LDC, 2); emit(op.OP_IAND); emit(op.OP_ISTORE_3);
  emit(op.OP_ALOAD_1); emit(op.OP_ILOAD_2); emit(op.OP_ILOAD_3); emit(op.OP_SIPUSH); emitU16(10007); emit(op.OP_IREM);
  emit(op.OP_IASTORE);
  emitOp2(op.OP_IINC, 2, 1);
  emitGotoTo(qFill);
  patchBranch(bQFillEnd, curPos);

  // qsort(arr, 0, len - 1)
  emit(op.OP_ALOAD_1); emit(op.OP_ICONST_0); emit(op.OP_ILOAD_0); emit(op.OP_ICONST_1); emit(op.OP_ISUB);
  emitOpU16(op.OP_INVOKESTATIC, M_QSORT);

  // Hash sorted elements and intentionally probe arr[len] inside try/catch (AIOOBE)
  emit(op.OP_ICONST_0); emitOp1(op.OP_ISTORE, 4);
  emit(op.OP_ICONST_0); emit(op.OP_ISTORE_2);
  const qSum = curPos;
  emit(op.OP_ILOAD_2); emit(op.OP_ILOAD_0); emit(op.OP_ICONST_1); emit(op.OP_IADD); // goes to len!
  const bQSumEnd = emitBranch(op.OP_IF_ICMPGE);
  const tryIdxStart = curPos;
  emitOp1(op.OP_ILOAD, 4); emitOp1(op.OP_BIPUSH, 31); emit(op.OP_IMUL);
  emit(op.OP_ALOAD_1); emit(op.OP_ILOAD_2); emit(op.OP_IALOAD);
  emit(op.OP_IADD); emitOp1(op.OP_ISTORE, 4);
  const tryIdxEnd = curPos;
  const bQOk = emitBranch(op.OP_GOTO);
  const catchIdxPc = curPos;
  emit(op.OP_POP); // discard AIOOBE
  emitOp1(op.OP_ILOAD, 4); emit(op.OP_SIPUSH); emitU16(4242); emit(op.OP_IXOR); emitOp1(op.OP_ISTORE, 4);
  patchBranch(bQOk, curPos);
  addCatch(tryIdxStart, tryIdxEnd, catchIdxPc, CLS_AIOOB_EXC);
  emitOp2(op.OP_IINC, 2, 1);
  emitGotoTo(qSum);
  patchBranch(bQSumEnd, curPos);
  emitOp1(op.OP_ILOAD, 4); emit(op.OP_IRETURN);
  endMethod(M_BENCH_QSORT, CLS_OBJECT, 5, 1);

  // -------------------------------------------------------------------------
  // Workload 3: M_BENCH_EXPR_EXC(rounds) -> Multi-frame ArithmeticException Unwinding
  // locals: 0=rounds, 1=i, 2=acc, 3=expr
  // -------------------------------------------------------------------------
  beginMethod();
  emit(op.OP_ICONST_0); emit(op.OP_ISTORE_2);
  emit(op.OP_ICONST_1); emit(op.OP_ISTORE_1);
  const eLoop = curPos;
  emit(op.OP_ILOAD_1); emit(op.OP_ILOAD_0);
  const bEEnd = emitBranch(op.OP_IF_ICMPGT);
  // expr = buildExpr(4, i * 7 + 3)
  emit(op.OP_ICONST_4);
  emit(op.OP_ILOAD_1); emitOp1(op.OP_BIPUSH, 7); emit(op.OP_IMUL); emit(op.OP_ICONST_3); emit(op.OP_IADD);
  emitOpU16(op.OP_INVOKESTATIC, M_BUILD_EXPR);
  emit(op.OP_ASTORE_3);
  // try { acc = acc * 37 + expr.eval(i % 5 - 2); } catch (ArithmeticException) { acc = acc * 37 + 9001 + i; }
  const tryEvalStart = curPos;
  emit(op.OP_ILOAD_2); emitOp1(op.OP_BIPUSH, 37); emit(op.OP_IMUL);
  emit(op.OP_ALOAD_3);
  emit(op.OP_ILOAD_1); emit(op.OP_ICONST_5); emit(op.OP_IREM); emit(op.OP_ICONST_2); emit(op.OP_ISUB);
  emitOp2(op.OP_INVOKEVIRTUAL, 0, 2);
  emit(op.OP_IADD); emit(op.OP_ISTORE_2);
  const tryEvalEnd = curPos;
  const bEOk = emitBranch(op.OP_GOTO);
  const catchArithPc = curPos;
  emit(op.OP_POP); // discard ArithmeticException
  emit(op.OP_ILOAD_2); emitOp1(op.OP_BIPUSH, 37); emit(op.OP_IMUL);
  emit(op.OP_SIPUSH); emitU16(9001); emit(op.OP_IADD);
  emit(op.OP_ILOAD_1); emit(op.OP_IADD); emit(op.OP_ISTORE_2);
  patchBranch(bEOk, curPos);
  addCatch(tryEvalStart, tryEvalEnd, catchArithPc, CLS_ARITH_EXC);
  emitOp2(op.OP_IINC, 1, 1);
  emitGotoTo(eLoop);
  patchBranch(bEEnd, curPos);
  emit(op.OP_ILOAD_2); emit(op.OP_IRETURN);
  endMethod(M_BENCH_EXPR_EXC, CLS_OBJECT, 4, 1);

  // -------------------------------------------------------------------------
  // Workload 4: M_BENCH_BST_GC(epochs, nodesPerEpoch) -> BST + Comparable + GC Cycles
  // locals: 0=epochs, 1=nodesPerEpoch, 2=e, 3=i, 4=root, 5=seed, 6=acc, 7=node
  // -------------------------------------------------------------------------
  beginMethod();
  emit(op.OP_SIPUSH); emitU16(4242); emitOp1(op.OP_ISTORE, 5);
  emit(op.OP_ICONST_0); emitOp1(op.OP_ISTORE, 6);
  emit(op.OP_ICONST_0); emit(op.OP_ISTORE_2);
  const epochLoop = curPos;
  emit(op.OP_ILOAD_2); emit(op.OP_ILOAD_0);
  const bEpochEnd = emitBranch(op.OP_IF_ICMPGE);
  emit(op.OP_ACONST_NULL); emitOp1(op.OP_ASTORE, 4); // root = null (old tree becomes garbage!)
  emit(op.OP_ICONST_0); emit(op.OP_ISTORE_3);
  const nodeLoop = curPos;
  emit(op.OP_ILOAD_3); emit(op.OP_ILOAD_1);
  const bNodeEnd = emitBranch(op.OP_IF_ICMPGE);
  // seed = (seed * 1103515245 + 12345) & 0x7fffffff
  emitOp1(op.OP_ILOAD, 5); emitOp1(op.OP_LDC, 0); emit(op.OP_IMUL);
  emitOp1(op.OP_LDC, 1); emit(op.OP_IADD); emitOp1(op.OP_LDC, 2); emit(op.OP_IAND);
  emitOp1(op.OP_ISTORE, 5);
  // node = new TreeNode(seed % 503, i + e * 100)
  emitOpU16(op.OP_NEW, CLS_TREE_NODE); emit(op.OP_DUP);
  emitOp1(op.OP_ILOAD, 5); emit(op.OP_SIPUSH); emitU16(503); emit(op.OP_IREM);
  emit(op.OP_ILOAD_3); emit(op.OP_ILOAD_2); emitOp1(op.OP_BIPUSH, 100); emit(op.OP_IMUL); emit(op.OP_IADD);
  emitOpU16(op.OP_INVOKESPECIAL, M_NODE_INIT);
  emitOp1(op.OP_ASTORE, 7);
  // root = bstInsert(root, node)
  emitOp1(op.OP_ALOAD, 4); emitOp1(op.OP_ALOAD, 7);
  emitOpU16(op.OP_INVOKESTATIC, M_BST_INSERT);
  emitOp1(op.OP_ASTORE, 4);
  emitOp2(op.OP_IINC, 3, 1);
  emitGotoTo(nodeLoop);
  patchBranch(bNodeEnd, curPos);
  // acc = acc * 17 + bstTraverse(root, 0) + gcHint()
  emitOp1(op.OP_ILOAD, 6); emitOp1(op.OP_BIPUSH, 17); emit(op.OP_IMUL);
  emitOp1(op.OP_ALOAD, 4); emit(op.OP_ICONST_0); emitOpU16(op.OP_INVOKESTATIC, M_BST_TRAVERSE);
  emit(op.OP_IADD);
  emit(op.OP_GC_HINT); // Triggers relaxed-SIMD mark-sweep GC!
  emit(op.OP_IADD); emitOp1(op.OP_ISTORE, 6);
  emitOp2(op.OP_IINC, 2, 1);
  emitGotoTo(epochLoop);
  patchBranch(bEpochEnd, curPos);
  emitOp1(op.OP_ILOAD, 6); emit(op.OP_IRETURN);
  endMethod(M_BENCH_BST_GC, CLS_OBJECT, 8, 2);

  // -------------------------------------------------------------------------
  // Workload 5: M_BENCH_DFA_SWITCH(steps) -> TABLESWITCH State Machine
  // locals: 0=steps, 1=i, 2=state, 3=acc
  // -------------------------------------------------------------------------
  beginMethod();
  emit(op.OP_ICONST_0); emit(op.OP_ISTORE_2);
  emitOp1(op.OP_LDC, 4); emit(op.OP_ISTORE_3);
  emit(op.OP_ICONST_0); emit(op.OP_ISTORE_1);
  const dfaLoop = curPos;
  emit(op.OP_ILOAD_1); emit(op.OP_ILOAD_0);
  const bDfaEnd = emitBranch(op.OP_IF_ICMPGE);
  emit(op.OP_ILOAD_2);
  const swPc = curPos;
  emit(op.OP_TABLESWITCH);
  const swDefPos = curPos; emitU16(0); // default offset
  emitU16(0); // low = 0
  emitU16(3); // high = 3
  const swCase0 = curPos; emitU16(0);
  const swCase1 = curPos; emitU16(0);
  const swCase2 = curPos; emitU16(0);
  const swCase3 = curPos; emitU16(0);

  // case 0: acc = (acc ^ (i * 3 + 7)) * FNV; state = (i & 3)
  const c0Pc = curPos;
  emit(op.OP_ILOAD_3); emit(op.OP_ILOAD_1); emit(op.OP_ICONST_3); emit(op.OP_IMUL);
  emitOp1(op.OP_BIPUSH, 7); emit(op.OP_IADD); emit(op.OP_IXOR);
  emitOp1(op.OP_LDC, 3); emit(op.OP_IMUL); emit(op.OP_ISTORE_3);
  emit(op.OP_ILOAD_1); emit(op.OP_ICONST_3); emit(op.OP_IAND); emit(op.OP_ISTORE_2);
  const bC0 = emitBranch(op.OP_GOTO);

  // case 1: acc = (acc + (i << 2)) ^ 0x5a5a; state = 2
  const c1Pc = curPos;
  emit(op.OP_ILOAD_3); emit(op.OP_ILOAD_1); emit(op.OP_ICONST_2); emit(op.OP_ISHL);
  emit(op.OP_IADD); emit(op.OP_SIPUSH); emitU16(0x5a5a); emit(op.OP_IXOR); emit(op.OP_ISTORE_3);
  emit(op.OP_ICONST_2); emit(op.OP_ISTORE_2);
  const bC1 = emitBranch(op.OP_GOTO);

  // case 2: acc = ((acc >>> 3) ^ acc) + i; state = 3
  const c2Pc = curPos;
  emit(op.OP_ILOAD_3); emit(op.OP_DUP); emit(op.OP_ICONST_3); emit(op.OP_IUSHR);
  emit(op.OP_IXOR); emit(op.OP_ILOAD_1); emit(op.OP_IADD); emit(op.OP_ISTORE_3);
  emit(op.OP_ICONST_3); emit(op.OP_ISTORE_2);
  const bC2 = emitBranch(op.OP_GOTO);

  // case 3 & default: acc = (acc - i * 11) * 31; state = (acc & 3)
  const c3Pc = curPos;
  emit(op.OP_ILOAD_3); emit(op.OP_ILOAD_1); emitOp1(op.OP_BIPUSH, 11); emit(op.OP_IMUL);
  emit(op.OP_ISUB); emitOp1(op.OP_BIPUSH, 31); emit(op.OP_IMUL); emit(op.OP_ISTORE_3);
  emit(op.OP_ILOAD_3); emit(op.OP_ICONST_3); emit(op.OP_IAND); emit(op.OP_ISTORE_2);

  // Patch switch table entries (relative to swPc)
  patchSwitchSlot(swPc, swDefPos, c3Pc);
  patchSwitchSlot(swPc, swCase0, c0Pc);
  patchSwitchSlot(swPc, swCase1, c1Pc);
  patchSwitchSlot(swPc, swCase2, c2Pc);
  patchSwitchSlot(swPc, swCase3, c3Pc);

  patchBranch(bC0, curPos);
  patchBranch(bC1, curPos);
  patchBranch(bC2, curPos);
  emitOp2(op.OP_IINC, 1, 1);
  emitGotoTo(dfaLoop);
  patchBranch(bDfaEnd, curPos);
  emit(op.OP_ILOAD_3); emit(op.OP_IRETURN);
  endMethod(M_BENCH_DFA_SWITCH, CLS_OBJECT, 4, 1);
}
