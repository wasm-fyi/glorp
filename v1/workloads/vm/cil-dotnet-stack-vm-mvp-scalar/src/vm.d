module vm;

import types;
import opcodes;
import heap;
import metadata;

extern(C):

enum MAX_EVAL_STACK   = 2048;
enum MAX_VAR_SLOTS    = 2048;
enum MAX_CALL_FRAMES  = 64;
enum MAX_FINALLY_PEND = 64;

struct CallFrame {
    uint methodId;
    uint genericInstId;
    uint pc;            /* method-relative PC */
    uint evalBase;
    uint argsBase;
    uint localsBase;
    uint argCount;
    uint localCount;
}

enum FinallyMode : ubyte {
    ResumeLeave = 0,
    ResumeThrow = 1,
}

struct PendingFinally {
    FinallyMode mode;
    uint        frameDepth;
    uint        clauseIndex; /* absolute index into CilImage.clauses */
    uint        leaveTarget; /* method-relative PC if mode == ResumeLeave */
    uint        exceptionObj; /* handle if mode == ResumeThrow */
}

struct CilVM {
    CilImage*                         image;
    Metadata*                         md;
    CilHeap*                          heap;

    EvalSlot[MAX_EVAL_STACK]          evalStack;
    uint                              sp;

    EvalSlot[MAX_VAR_SLOTS]           varSlots;
    uint                              varTop;

    CallFrame[MAX_CALL_FRAMES]        frames;
    uint                              frameDepth;

    PendingFinally[MAX_FINALLY_PEND]  finallyStack;
    uint                              finallyDepth;

    ulong                             insnExecuted;
    ulong                             throwsHandled;
    ulong                             finallyExecuted;
    ulong                             virtualCalls;
    uint                              unhandledException;
}

void vmInit(ref CilVM vm, CilImage* img, Metadata* md, CilHeap* h) {
    vm.image = img;
    vm.md = md;
    vm.heap = h;
    vm.sp = 0;
    vm.varTop = 0;
    vm.frameDepth = 0;
    vm.finallyDepth = 0;
    vm.insnExecuted = 0;
    vm.throwsHandled = 0;
    vm.finallyExecuted = 0;
    vm.virtualCalls = 0;
    vm.unhandledException = 0;
}

private void pushSlot(ref CilVM vm, EvalSlot s) {
    if (vm.sp < MAX_EVAL_STACK) {
        vm.evalStack[vm.sp++] = s;
    }
}

private EvalSlot popSlot(ref CilVM vm) {
    if (vm.sp > 0) {
        return vm.evalStack[--vm.sp];
    }
    return EvalSlot.init;
}

private EvalSlot makeI4(int v) {
    EvalSlot s;
    s.kind = StackKind.I4;
    s.typeId = TID_I4;
    s.i64Val = cast(long)v;
    return s;
}

private EvalSlot makeI8(long v) {
    EvalSlot s;
    s.kind = StackKind.I8;
    s.typeId = TID_I8;
    s.i64Val = v;
    return s;
}

private EvalSlot makeObj(uint handle, uint tid) {
    EvalSlot s;
    s.kind = StackKind.ObjRef;
    s.typeId = tid;
    s.i64Val = cast(long)handle;
    return s;
}

private ubyte* resolvePtrBytes(ref CilVM vm, const ref EvalSlot ptrSlot, out uint availSize) {
    if (ptrSlot.ptrTarget == PtrTarget.LocalSlot) {
        EvalSlot* loc = &vm.varSlots[ptrSlot.ptrIndex];
        availSize = loc.structSize > ptrSlot.ptrSubOffset ? (loc.structSize - ptrSlot.ptrSubOffset) : 0;
        return &loc.structBytes[ptrSlot.ptrSubOffset];
    } else if (ptrSlot.ptrTarget == PtrTarget.ArgSlot) {
        EvalSlot* arg = &vm.varSlots[ptrSlot.ptrIndex];
        availSize = arg.structSize > ptrSlot.ptrSubOffset ? (arg.structSize - ptrSlot.ptrSubOffset) : 0;
        return &arg.structBytes[ptrSlot.ptrSubOffset];
    } else {
        uint off = ptrSlot.ptrIndex + ptrSlot.ptrSubOffset;
        availSize = (off < HEAP_BYTES) ? (HEAP_BYTES - off) : 0;
        return &vm.heap.arena[off];
    }
}

private void pushFrame(ref CilVM vm, uint methodId, uint genericInstId) {
    MethodDesc* m = &vm.image.methods[methodId];
    uint argsBase = vm.varTop;
    /* Pop args in reverse order from eval stack into varSlots[argsBase .. argsBase + argCount] */
    for (int i = cast(int)m.argCount - 1; i >= 0; i--) {
        vm.varSlots[argsBase + cast(uint)i] = popSlot(vm);
    }
    uint localsBase = argsBase + m.argCount;
    for (uint i = 0; i < m.localCount; i++) {
        vm.varSlots[localsBase + i] = EvalSlot.init;
    }
    vm.varTop = localsBase + m.localCount;

    CallFrame* f = &vm.frames[vm.frameDepth++];
    f.methodId = methodId;
    f.genericInstId = genericInstId != 0 ? genericInstId : m.defaultGenericInst;
    f.pc = 0;
    f.evalBase = vm.sp;
    f.argsBase = argsBase;
    f.localsBase = localsBase;
    f.argCount = m.argCount;
    f.localCount = m.localCount;
}

/* Dispatch structured exception unwinding (ECMA-335 try/catch/finally semantics) */
private void unwindException(ref CilVM vm, uint exHandle, uint resumeClauseMin = 0) {
    uint exTid = (exHandle != 0) ? vm.heap.objects[exHandle].typeId : TID_NULL_REF_EXC;

    while (vm.frameDepth > 0) {
        CallFrame* f = &vm.frames[vm.frameDepth - 1];
        MethodDesc* m = &vm.image.methods[f.methodId];
        uint curPc = (f.pc > 0) ? (f.pc - 1) : 0;

        /* Scan exception clauses innermost-first (clause table ordered inner to outer) */
        for (uint c = resumeClauseMin; c < m.clauseCount; c++) {
            uint absIdx = m.clauseStart + c;
            ExceptionClause* cl = &vm.image.clauses[absIdx];
            if (curPc >= cl.tryStart && curPc < cl.tryEnd) {
                if (cl.kind == ClauseKind.Finally || cl.kind == ClauseKind.Fault) {
                    /* Run finally handler before continuing exception unwind */
                    PendingFinally* pf = &vm.finallyStack[vm.finallyDepth++];
                    pf.mode = FinallyMode.ResumeThrow;
                    pf.frameDepth = vm.frameDepth;
                    pf.clauseIndex = c + 1;
                    pf.leaveTarget = 0;
                    pf.exceptionObj = exHandle;
                    vm.sp = f.evalBase;
                    f.pc = cl.handlerStart;
                    vm.finallyExecuted++;
                    return;
                } else if (cl.kind == ClauseKind.Catch) {
                    if (isAssignableTo(*vm.md, exTid, cl.catchTypeId)) {
                        vm.sp = f.evalBase;
                        pushSlot(vm, makeObj(exHandle, exTid));
                        f.pc = cl.handlerStart;
                        vm.throwsHandled++;
                        return;
                    }
                }
            }
        }

        /* Pop frame and continue unwinding caller */
        vm.sp = f.evalBase;
        vm.varTop = f.argsBase;
        vm.frameDepth--;
        resumeClauseMin = 0;
    }

    vm.unhandledException = exHandle;
}

/* Execute LEAVE target: run any enclosing Finally blocks before jumping to target */
private void executeLeave(ref CilVM vm, uint targetPc, uint startClauseIdx = 0) {
    CallFrame* f = &vm.frames[vm.frameDepth - 1];
    MethodDesc* m = &vm.image.methods[f.methodId];
    uint curPc = (f.pc > 0) ? (f.pc - 1) : 0;

    for (uint c = startClauseIdx; c < m.clauseCount; c++) {
        ExceptionClause* cl = &vm.image.clauses[m.clauseStart + c];
        if (cl.kind == ClauseKind.Finally) {
            bool inTry = (curPc >= cl.tryStart && curPc < cl.tryEnd);
            bool targetInTry = (targetPc >= cl.tryStart && targetPc < cl.tryEnd);
            if (inTry && !targetInTry) {
                PendingFinally* pf = &vm.finallyStack[vm.finallyDepth++];
                pf.mode = FinallyMode.ResumeLeave;
                pf.frameDepth = vm.frameDepth;
                pf.clauseIndex = c + 1;
                pf.leaveTarget = targetPc;
                pf.exceptionObj = 0;
                vm.sp = f.evalBase;
                f.pc = cl.handlerStart;
                vm.finallyExecuted++;
                return;
            }
        }
    }

    vm.sp = f.evalBase;
    f.pc = targetPc;
}

EvalSlot vmInvoke(ref CilVM vm, uint entryMethodId, uint genericInstId, const(EvalSlot)* args, uint argCount) {
    vm.sp = 0;
    vm.varTop = 0;
    vm.frameDepth = 0;
    vm.finallyDepth = 0;
    vm.unhandledException = 0;

    for (uint i = 0; i < argCount; i++) {
        pushSlot(vm, args[i]);
    }
    pushFrame(vm, entryMethodId, genericInstId);

    uint fuel = 500000;
    while (vm.frameDepth > 0 && fuel-- > 0) {
        CallFrame* f = &vm.frames[vm.frameDepth - 1];
        MethodDesc* m = &vm.image.methods[f.methodId];
        if (f.pc >= m.codeLen) break;

        CilInsn insn = vm.image.code[m.codeStart + f.pc];
        f.pc++;
        vm.insnExecuted++;

        final switch (insn.op) {
            case CilOp.NOP:
                break;
            case CilOp.LDNULL:
                pushSlot(vm, makeObj(0, TID_OBJECT));
                break;
            case CilOp.LDC_I4:
                pushSlot(vm, makeI4(cast(int)insn.imm64));
                break;
            case CilOp.LDC_I8:
                pushSlot(vm, makeI8(insn.imm64));
                break;
            case CilOp.LDC_R8: {
                EvalSlot s;
                s.kind = StackKind.R8;
                s.typeId = TID_R8;
                s.i64Val = insn.imm64;
                s.r8Val = *cast(double*)&insn.imm64;
                pushSlot(vm, s);
                break;
            }
            case CilOp.LDARG:
                pushSlot(vm, vm.varSlots[f.argsBase + insn.a]);
                break;
            case CilOp.STARG:
                vm.varSlots[f.argsBase + insn.a] = popSlot(vm);
                break;
            case CilOp.LDLOC:
                pushSlot(vm, vm.varSlots[f.localsBase + insn.a]);
                break;
            case CilOp.STLOC:
                vm.varSlots[f.localsBase + insn.a] = popSlot(vm);
                break;
            case CilOp.LDLOCA: {
                EvalSlot p;
                p.kind = StackKind.ManagedPtr;
                p.ptrTarget = PtrTarget.LocalSlot;
                p.ptrIndex = f.localsBase + insn.a;
                p.ptrSubOffset = 0;
                p.typeId = vm.varSlots[p.ptrIndex].typeId;
                p.genericInstId = vm.varSlots[p.ptrIndex].genericInstId;
                pushSlot(vm, p);
                break;
            }
            case CilOp.LDARGA: {
                EvalSlot p;
                p.kind = StackKind.ManagedPtr;
                p.ptrTarget = PtrTarget.ArgSlot;
                p.ptrIndex = f.argsBase + insn.a;
                p.ptrSubOffset = 0;
                p.typeId = vm.varSlots[p.ptrIndex].typeId;
                p.genericInstId = vm.varSlots[p.ptrIndex].genericInstId;
                pushSlot(vm, p);
                break;
            }
            case CilOp.DUP: {
                EvalSlot top = vm.evalStack[vm.sp - 1];
                pushSlot(vm, top);
                break;
            }
            case CilOp.POP:
                popSlot(vm);
                break;

            case CilOp.ADD: {
                EvalSlot b = popSlot(vm), a = popSlot(vm);
                if (a.kind == StackKind.I4 && b.kind == StackKind.I4)
                    pushSlot(vm, makeI4(cast(int)(a.i64Val + b.i64Val)));
                else
                    pushSlot(vm, makeI8(a.i64Val + b.i64Val));
                break;
            }
            case CilOp.SUB: {
                EvalSlot b = popSlot(vm), a = popSlot(vm);
                if (a.kind == StackKind.I4 && b.kind == StackKind.I4)
                    pushSlot(vm, makeI4(cast(int)(a.i64Val - b.i64Val)));
                else
                    pushSlot(vm, makeI8(a.i64Val - b.i64Val));
                break;
            }
            case CilOp.MUL: {
                EvalSlot b = popSlot(vm), a = popSlot(vm);
                if (a.kind == StackKind.I4 && b.kind == StackKind.I4)
                    pushSlot(vm, makeI4(cast(int)(a.i64Val * b.i64Val)));
                else
                    pushSlot(vm, makeI8(a.i64Val * b.i64Val));
                break;
            }
            case CilOp.DIV: {
                EvalSlot b = popSlot(vm), a = popSlot(vm);
                long d = b.i64Val == 0 ? 1 : b.i64Val;
                if (a.kind == StackKind.I4 && b.kind == StackKind.I4)
                    pushSlot(vm, makeI4(cast(int)(a.i64Val / d)));
                else
                    pushSlot(vm, makeI8(a.i64Val / d));
                break;
            }
            case CilOp.REM: {
                EvalSlot b = popSlot(vm), a = popSlot(vm);
                long d = b.i64Val == 0 ? 1 : b.i64Val;
                pushSlot(vm, makeI8(a.i64Val % d));
                break;
            }
            case CilOp.NEG: {
                EvalSlot a = popSlot(vm);
                a.i64Val = -a.i64Val;
                pushSlot(vm, a);
                break;
            }
            case CilOp.AND: {
                EvalSlot b = popSlot(vm), a = popSlot(vm);
                pushSlot(vm, makeI8(a.i64Val & b.i64Val));
                break;
            }
            case CilOp.OR: {
                EvalSlot b = popSlot(vm), a = popSlot(vm);
                pushSlot(vm, makeI8(a.i64Val | b.i64Val));
                break;
            }
            case CilOp.XOR: {
                EvalSlot b = popSlot(vm), a = popSlot(vm);
                pushSlot(vm, makeI8(a.i64Val ^ b.i64Val));
                break;
            }
            case CilOp.SHL: {
                EvalSlot b = popSlot(vm), a = popSlot(vm);
                pushSlot(vm, makeI8(a.i64Val << (b.i64Val & 63)));
                break;
            }
            case CilOp.SHR: {
                EvalSlot b = popSlot(vm), a = popSlot(vm);
                pushSlot(vm, makeI8(a.i64Val >> (b.i64Val & 63)));
                break;
            }
            case CilOp.CEQ: {
                EvalSlot b = popSlot(vm), a = popSlot(vm);
                pushSlot(vm, makeI4(a.i64Val == b.i64Val ? 1 : 0));
                break;
            }
            case CilOp.CGT: {
                EvalSlot b = popSlot(vm), a = popSlot(vm);
                pushSlot(vm, makeI4(a.i64Val > b.i64Val ? 1 : 0));
                break;
            }
            case CilOp.CLT: {
                EvalSlot b = popSlot(vm), a = popSlot(vm);
                pushSlot(vm, makeI4(a.i64Val < b.i64Val ? 1 : 0));
                break;
            }
            case CilOp.CONV_I4: {
                EvalSlot a = popSlot(vm);
                pushSlot(vm, makeI4(cast(int)a.i64Val));
                break;
            }
            case CilOp.CONV_I8: {
                EvalSlot a = popSlot(vm);
                pushSlot(vm, makeI8(a.i64Val));
                break;
            }
            case CilOp.CONV_R8: {
                EvalSlot a = popSlot(vm);
                EvalSlot r;
                r.kind = StackKind.R8;
                r.typeId = TID_R8;
                r.r8Val = cast(double)a.i64Val;
                pushSlot(vm, r);
                break;
            }

            case CilOp.BR:
                f.pc = insn.a;
                break;
            case CilOp.BRFALSE: {
                EvalSlot v = popSlot(vm);
                if (v.i64Val == 0) f.pc = insn.a;
                break;
            }
            case CilOp.BRTRUE: {
                EvalSlot v = popSlot(vm);
                if (v.i64Val != 0) f.pc = insn.a;
                break;
            }
            case CilOp.BEQ: {
                EvalSlot b = popSlot(vm), a = popSlot(vm);
                if (a.i64Val == b.i64Val) f.pc = insn.a;
                break;
            }
            case CilOp.BNE_UN: {
                EvalSlot b = popSlot(vm), a = popSlot(vm);
                if (a.i64Val != b.i64Val) f.pc = insn.a;
                break;
            }
            case CilOp.BLT: {
                EvalSlot b = popSlot(vm), a = popSlot(vm);
                if (a.i64Val < b.i64Val) f.pc = insn.a;
                break;
            }
            case CilOp.BGE: {
                EvalSlot b = popSlot(vm), a = popSlot(vm);
                if (a.i64Val >= b.i64Val) f.pc = insn.a;
                break;
            }
            case CilOp.BGT: {
                EvalSlot b = popSlot(vm), a = popSlot(vm);
                if (a.i64Val > b.i64Val) f.pc = insn.a;
                break;
            }
            case CilOp.BLE: {
                EvalSlot b = popSlot(vm), a = popSlot(vm);
                if (a.i64Val <= b.i64Val) f.pc = insn.a;
                break;
            }
            case CilOp.RET: {
                bool hasRet = (vm.sp > f.evalBase);
                EvalSlot retVal = hasRet ? popSlot(vm) : EvalSlot.init;
                vm.sp = f.evalBase;
                vm.varTop = f.argsBase;
                vm.frameDepth--;
                if (vm.frameDepth == 0) {
                    return retVal;
                }
                if (hasRet) pushSlot(vm, retVal);
                break;
            }

            /* Value-type struct initialization via bulk-memory fill */
            case CilOp.INITOBJ: {
                EvalSlot ptr = popSlot(vm);
                uint tid = insn.a;
                uint sz = vm.md.types[tid].byteSize;
                if (ptr.ptrTarget == PtrTarget.LocalSlot || ptr.ptrTarget == PtrTarget.ArgSlot) {
                    EvalSlot* target = &vm.varSlots[ptr.ptrIndex];
                    target.kind = StackKind.ValueStruct;
                    target.typeId = tid;
                    target.genericInstId = insn.b;
                    target.structSize = cast(ushort)sz;
                    bulkZeroBytes(&target.structBytes[0], sz);
                } else {
                    uint avail;
                    ubyte* dst = resolvePtrBytes(vm, ptr, avail);
                    if (sz <= avail) bulkZeroBytes(dst, sz);
                }
                break;
            }

            /* Value-type struct load onto evaluation stack via bulk-memory copy */
            case CilOp.LDOBJ: {
                EvalSlot ptr = popSlot(vm);
                uint tid = insn.a;
                uint sz = vm.md.types[tid].byteSize;
                EvalSlot val;
                val.kind = StackKind.ValueStruct;
                val.typeId = tid;
                val.genericInstId = insn.b;
                val.structSize = cast(ushort)sz;
                uint avail;
                ubyte* src = resolvePtrBytes(vm, ptr, avail);
                if (sz <= avail && sz <= 32) {
                    copyStructPayload(*vm.heap, &val.structBytes[0], src, sz);
                }
                pushSlot(vm, val);
                break;
            }

            /* Value-type struct store from evaluation stack via bulk-memory copy */
            case CilOp.STOBJ: {
                EvalSlot val = popSlot(vm);
                EvalSlot ptr = popSlot(vm);
                uint tid = insn.a;
                uint sz = vm.md.types[tid].byteSize;
                if (ptr.ptrTarget == PtrTarget.LocalSlot || ptr.ptrTarget == PtrTarget.ArgSlot) {
                    EvalSlot* target = &vm.varSlots[ptr.ptrIndex];
                    target.kind = StackKind.ValueStruct;
                    target.typeId = tid;
                    target.structSize = cast(ushort)sz;
                    copyStructPayload(*vm.heap, &target.structBytes[0], &val.structBytes[0], sz);
                } else {
                    uint avail;
                    ubyte* dst = resolvePtrBytes(vm, ptr, avail);
                    if (sz <= avail && sz <= 32) {
                        copyStructPayload(*vm.heap, dst, &val.structBytes[0], sz);
                    }
                }
                break;
            }

            /* Direct bulk-memory struct copy between two managed pointers: cpobj(dstPtr, srcPtr) */
            case CilOp.CPOBJ: {
                EvalSlot srcPtr = popSlot(vm);
                EvalSlot dstPtr = popSlot(vm);
                uint tid = insn.a;
                uint sz = vm.md.types[tid].byteSize;
                uint srcAvail, dstAvail;
                ubyte* src = resolvePtrBytes(vm, srcPtr, srcAvail);
                if (dstPtr.ptrTarget == PtrTarget.LocalSlot || dstPtr.ptrTarget == PtrTarget.ArgSlot) {
                    vm.varSlots[dstPtr.ptrIndex].kind = StackKind.ValueStruct;
                    vm.varSlots[dstPtr.ptrIndex].typeId = tid;
                    vm.varSlots[dstPtr.ptrIndex].structSize = cast(ushort)sz;
                }
                ubyte* dst = resolvePtrBytes(vm, dstPtr, dstAvail);
                if (sz <= srcAvail && sz <= dstAvail) {
                    copyStructPayload(*vm.heap, dst, src, sz);
                }
                break;
            }

            case CilOp.NEWOBJ: {
                uint tid = insn.a;
                uint ginst = insn.b;
                uint handle = allocObject(*vm.heap, tid, ginst, vm.md.types[tid].byteSize, 0);
                pushSlot(vm, makeObj(handle, tid));
                break;
            }

            /* Load field from ObjRef, ValueStruct, or ManagedPtr */
            case CilOp.LDFLD: {
                EvalSlot obj = popSlot(vm);
                uint tid = insn.a;
                uint fieldIdx = insn.b;
                FieldDesc fd = vm.md.fields[vm.md.types[tid].fieldStart + fieldIdx];
                const(ubyte)* basePtr = null;
                if (obj.kind == StackKind.ValueStruct) {
                    basePtr = &obj.structBytes[0];
                } else if (obj.kind == StackKind.ManagedPtr) {
                    uint avail;
                    basePtr = resolvePtrBytes(vm, obj, avail);
                } else {
                    uint handle = cast(uint)obj.i64Val;
                    if (handle == 0) {
                        uint ex = allocObject(*vm.heap, TID_NULL_REF_EXC, 0, 16, 0);
                        unwindException(vm, ex);
                        break;
                    }
                    basePtr = &vm.heap.arena[vm.heap.objects[handle].payloadOffset];
                }
                if (fd.size == 4) {
                    pushSlot(vm, makeI4(readI32LE(basePtr + fd.offset)));
                } else {
                    pushSlot(vm, makeI8(readI64LE(basePtr + fd.offset)));
                }
                break;
            }

            /* Store field into ObjRef or ManagedPtr */
            case CilOp.STFLD: {
                EvalSlot val = popSlot(vm);
                EvalSlot obj = popSlot(vm);
                uint tid = insn.a;
                uint fieldIdx = insn.b;
                FieldDesc fd = vm.md.fields[vm.md.types[tid].fieldStart + fieldIdx];
                ubyte* basePtr = null;
                if (obj.kind == StackKind.ManagedPtr) {
                    uint avail;
                    basePtr = resolvePtrBytes(vm, obj, avail);
                } else {
                    uint handle = cast(uint)obj.i64Val;
                    if (handle == 0) {
                        uint ex = allocObject(*vm.heap, TID_NULL_REF_EXC, 0, 16, 0);
                        unwindException(vm, ex);
                        break;
                    }
                    basePtr = &vm.heap.arena[vm.heap.objects[handle].payloadOffset];
                }
                if (fd.size == 4) {
                    writeI32LE(basePtr + fd.offset, cast(int)val.i64Val);
                } else {
                    writeI64LE(basePtr + fd.offset, val.i64Val);
                }
                break;
            }

            /* Load managed interior pointer to field */
            case CilOp.LDFLDA: {
                EvalSlot obj = popSlot(vm);
                uint tid = insn.a;
                uint fieldIdx = insn.b;
                FieldDesc fd = vm.md.fields[vm.md.types[tid].fieldStart + fieldIdx];
                EvalSlot p;
                p.kind = StackKind.ManagedPtr;
                p.typeId = fd.fieldTypeId;
                if (obj.kind == StackKind.ManagedPtr) {
                    p.ptrTarget = obj.ptrTarget;
                    p.ptrIndex = obj.ptrIndex;
                    p.ptrSubOffset = obj.ptrSubOffset + fd.offset;
                } else {
                    uint handle = cast(uint)obj.i64Val;
                    p.ptrTarget = PtrTarget.HeapOffset;
                    p.ptrIndex = vm.heap.objects[handle].payloadOffset;
                    p.ptrSubOffset = fd.offset;
                }
                pushSlot(vm, p);
                break;
            }

            case CilOp.LDSFLD:
                pushSlot(vm, vm.heap.statics[insn.a & 63u]);
                break;
            case CilOp.STSFLD:
                vm.heap.statics[insn.a & 63u] = popSlot(vm);
                break;

            case CilOp.NEWARR: {
                EvalSlot lenSlot = popSlot(vm);
                uint arrTid = insn.a;
                uint elemSz = vm.md.types[arrTid].byteSize;
                uint handle = allocArray(*vm.heap, arrTid, elemSz, cast(uint)lenSlot.i64Val);
                pushSlot(vm, makeObj(handle, arrTid));
                break;
            }

            case CilOp.LDELEM: {
                EvalSlot idxSlot = popSlot(vm);
                EvalSlot arrSlot = popSlot(vm);
                uint handle = cast(uint)arrSlot.i64Val;
                ObjHeader* hdr = &vm.heap.objects[handle];
                uint idx = cast(uint)idxSlot.i64Val;
                if (handle == 0 || idx >= hdr.arrayLen) {
                    uint ex = allocObject(*vm.heap, TID_INDEX_OOB_EXC, 0, 16, 0);
                    unwindException(vm, ex);
                    break;
                }
                ubyte* elemPtr = &vm.heap.arena[hdr.payloadOffset + idx * hdr.elemSize];
                uint elemTid = insn.a;
                if (vm.md.types[elemTid].kind == TypeKind.ValueType) {
                    EvalSlot vs;
                    vs.kind = StackKind.ValueStruct;
                    vs.typeId = elemTid;
                    vs.structSize = cast(ushort)hdr.elemSize;
                    copyStructPayload(*vm.heap, &vs.structBytes[0], elemPtr, hdr.elemSize);
                    pushSlot(vm, vs);
                } else if (elemTid == TID_OBJECT) {
                    uint hRef = cast(uint)readI32LE(elemPtr);
                    uint refTid = hRef != 0 ? vm.heap.objects[hRef].typeId : TID_OBJECT;
                    pushSlot(vm, makeObj(hRef, refTid));
                } else {
                    pushSlot(vm, makeI4(readI32LE(elemPtr)));
                }
                break;
            }

            case CilOp.STELEM: {
                EvalSlot val = popSlot(vm);
                EvalSlot idxSlot = popSlot(vm);
                EvalSlot arrSlot = popSlot(vm);
                uint handle = cast(uint)arrSlot.i64Val;
                ObjHeader* hdr = &vm.heap.objects[handle];
                uint idx = cast(uint)idxSlot.i64Val;
                if (handle == 0 || idx >= hdr.arrayLen) {
                    uint ex = allocObject(*vm.heap, TID_INDEX_OOB_EXC, 0, 16, 0);
                    unwindException(vm, ex);
                    break;
                }
                ubyte* elemPtr = &vm.heap.arena[hdr.payloadOffset + idx * hdr.elemSize];
                if (val.kind == StackKind.ValueStruct) {
                    copyStructPayload(*vm.heap, elemPtr, &val.structBytes[0], hdr.elemSize);
                } else {
                    writeI32LE(elemPtr, cast(int)val.i64Val);
                }
                break;
            }

            case CilOp.LDLEN: {
                EvalSlot arrSlot = popSlot(vm);
                uint handle = cast(uint)arrSlot.i64Val;
                pushSlot(vm, makeI4(cast(int)vm.heap.objects[handle].arrayLen));
                break;
            }

            /* Box value-type struct or primitive onto managed heap via bulk-memory copy */
            case CilOp.BOX: {
                EvalSlot val = popSlot(vm);
                uint tid = insn.a;
                uint sz = vm.md.types[tid].byteSize;
                uint handle = 0;
                if (val.kind == StackKind.ValueStruct) {
                    handle = boxValueStruct(*vm.heap, tid, insn.b, &val.structBytes[0], sz);
                } else {
                    ubyte[8] tmp;
                    if (sz == 4) writeI32LE(&tmp[0], cast(int)val.i64Val);
                    else writeI64LE(&tmp[0], val.i64Val);
                    handle = boxValueStruct(*vm.heap, tid, insn.b, &tmp[0], sz);
                }
                pushSlot(vm, makeObj(handle, tid));
                break;
            }

            case CilOp.UNBOX: {
                EvalSlot obj = popSlot(vm);
                uint targetTid = insn.a;
                uint handle = cast(uint)obj.i64Val;
                if (handle == 0 || !isAssignableTo(*vm.md, vm.heap.objects[handle].typeId, targetTid)) {
                    uint ex = allocObject(*vm.heap, TID_INVALID_CAST_EXC, 0, 16, 0);
                    unwindException(vm, ex);
                    break;
                }
                EvalSlot p;
                p.kind = StackKind.ManagedPtr;
                p.ptrTarget = PtrTarget.HeapOffset;
                p.ptrIndex = vm.heap.objects[handle].payloadOffset;
                p.ptrSubOffset = 0;
                p.typeId = targetTid;
                vm.heap.unboxCount++;
                pushSlot(vm, p);
                break;
            }

            /* Unbox.any: verifies exact type and bulk-copies boxed value struct back to eval stack */
            case CilOp.UNBOX_ANY: {
                EvalSlot obj = popSlot(vm);
                uint targetTid = insn.a;
                uint handle = cast(uint)obj.i64Val;
                if (handle == 0 || !isAssignableTo(*vm.md, vm.heap.objects[handle].typeId, targetTid)) {
                    uint ex = allocObject(*vm.heap, TID_INVALID_CAST_EXC, 0, 16, 0);
                    unwindException(vm, ex);
                    break;
                }
                ObjHeader* hdr = &vm.heap.objects[handle];
                vm.heap.unboxCount++;
                if (vm.md.types[targetTid].kind == TypeKind.ValueType) {
                    EvalSlot vs;
                    vs.kind = StackKind.ValueStruct;
                    vs.typeId = targetTid;
                    vs.structSize = cast(ushort)hdr.byteSize;
                    copyStructPayload(*vm.heap, &vs.structBytes[0], &vm.heap.arena[hdr.payloadOffset], hdr.byteSize);
                    pushSlot(vm, vs);
                } else if (targetTid == TID_I4) {
                    pushSlot(vm, makeI4(readI32LE(&vm.heap.arena[hdr.payloadOffset])));
                } else if (targetTid == TID_I8) {
                    pushSlot(vm, makeI8(readI64LE(&vm.heap.arena[hdr.payloadOffset])));
                } else {
                    pushSlot(vm, obj);
                }
                break;
            }

            case CilOp.ISINST: {
                EvalSlot obj = popSlot(vm);
                uint targetTid = insn.a;
                uint handle = cast(uint)obj.i64Val;
                if (handle != 0 && isAssignableTo(*vm.md, vm.heap.objects[handle].typeId, targetTid)) {
                    pushSlot(vm, obj);
                } else {
                    pushSlot(vm, makeObj(0, TID_OBJECT));
                }
                break;
            }

            case CilOp.CASTCLASS: {
                EvalSlot obj = popSlot(vm);
                uint targetTid = insn.a;
                uint handle = cast(uint)obj.i64Val;
                if (handle != 0 && !isAssignableTo(*vm.md, vm.heap.objects[handle].typeId, targetTid)) {
                    uint ex = allocObject(*vm.heap, TID_INVALID_CAST_EXC, 0, 16, 0);
                    writeI32LE(&vm.heap.arena[vm.heap.objects[ex].payloadOffset], cast(int)targetTid);
                    unwindException(vm, ex);
                    break;
                }
                pushSlot(vm, obj);
                break;
            }

            case CilOp.CALL: {
                pushFrame(vm, insn.a, insn.b);
                break;
            }

            /* Virtual dispatch through object type's vtable */
            case CilOp.CALLVIRT: {
                uint vslot = insn.a;
                uint callArgCount = insn.b; /* includes 'this' at bottom of args */
                EvalSlot thisObj = vm.evalStack[vm.sp - callArgCount];
                uint handle = cast(uint)thisObj.i64Val;
                if (handle == 0) {
                    uint ex = allocObject(*vm.heap, TID_NULL_REF_EXC, 0, 16, 0);
                    unwindException(vm, ex);
                    break;
                }
                uint actualTid = vm.heap.objects[handle].typeId;
                TypeDesc* td = &vm.md.types[actualTid];
                uint methodId = vm.md.methodVtable[td.vtableStart + vslot];
                vm.virtualCalls++;
                pushFrame(vm, methodId, vm.heap.objects[handle].genericInstId);
                break;
            }

            /* Constrained generic callvirt: resolves via GenericInst vtable without boxing value types! */
            case CilOp.CONSTRAINED_CALLVIRT: {
                uint vslot = insn.a;
                uint ginstId = insn.b != 0 ? insn.b : f.genericInstId;
                GenericInst* gi = &vm.md.genericInsts[ginstId];
                uint methodId = (vslot == 0) ? gi.vtableSlot0 : gi.vtableSlot1;
                vm.virtualCalls++;
                pushFrame(vm, methodId, ginstId);
                break;
            }

            /* Invoke native vtable function pointer via Wasm 2.0 reference-types indirect table */
            case CilOp.CALL_NATIVE_VTABLE: {
                EvalSlot arg1 = popSlot(vm);
                EvalSlot arg0 = popSlot(vm);
                EvalSlot target = popSlot(vm);
                uint nativeSlot = insn.a;
                const(ubyte)* ptr = null;
                uint sz = 0;
                if (target.kind == StackKind.ValueStruct) {
                    ptr = &target.structBytes[0];
                    sz = target.structSize;
                    if (nativeSlot == 0xFFFFu) nativeSlot = vm.md.types[target.typeId].nativeVtableStart;
                } else if (target.kind == StackKind.ManagedPtr) {
                    uint avail;
                    ptr = resolvePtrBytes(vm, target, avail);
                    sz = vm.md.types[target.typeId].byteSize;
                    if (nativeSlot == 0xFFFFu) nativeSlot = vm.md.types[target.typeId].nativeVtableStart;
                } else {
                    uint handle = cast(uint)target.i64Val;
                    ObjHeader* hdr = &vm.heap.objects[handle];
                    ptr = &vm.heap.arena[hdr.payloadOffset];
                    sz = hdr.byteSize;
                    if (nativeSlot == 0xFFFFu) nativeSlot = vm.md.types[hdr.typeId].nativeVtableStart;
                }
                long res = invokeNativeVtable(*vm.md, *vm.heap, nativeSlot, ptr, sz, arg0.i64Val, arg1.i64Val);
                pushSlot(vm, makeI8(res));
                break;
            }

            case CilOp.THROW: {
                EvalSlot exSlot = popSlot(vm);
                unwindException(vm, cast(uint)exSlot.i64Val, 0);
                break;
            }

            case CilOp.LEAVE: {
                executeLeave(vm, insn.a, 0);
                break;
            }

            case CilOp.ENDFINALLY: {
                if (vm.finallyDepth == 0) break;
                PendingFinally pf = vm.finallyStack[--vm.finallyDepth];
                if (pf.mode == FinallyMode.ResumeLeave) {
                    executeLeave(vm, pf.leaveTarget, pf.clauseIndex);
                } else {
                    unwindException(vm, pf.exceptionObj, pf.clauseIndex);
                }
                break;
            }
        }
    }

    return EvalSlot.init;
}
