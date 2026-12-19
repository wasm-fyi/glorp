module opcodes;

import types;

extern(C):

enum CilOp : ubyte {
    NOP = 0,
    LDNULL,
    LDC_I4,
    LDC_I8,
    LDC_R8,
    LDARG,
    STARG,
    LDLOC,
    STLOC,
    LDLOCA,
    LDARGA,
    DUP,
    POP,

    /* Arithmetic, bitwise & compare */
    ADD,
    SUB,
    MUL,
    DIV,
    REM,
    NEG,
    AND,
    OR,
    XOR,
    SHL,
    SHR,
    CEQ,
    CGT,
    CLT,
    CONV_I4,
    CONV_I8,
    CONV_R8,

    /* Control flow */
    BR,
    BRFALSE,
    BRTRUE,
    BEQ,
    BNE_UN,
    BLT,
    BGE,
    BGT,
    BLE,
    RET,

    /* Value structs, objects, fields & arrays */
    INITOBJ,
    LDOBJ,
    STOBJ,
    CPOBJ,
    NEWOBJ,
    LDFLD,
    STFLD,
    LDFLDA,
    LDSFLD,
    STSFLD,
    NEWARR,
    LDELEM,
    STELEM,
    LDLEN,
    BOX,
    UNBOX,
    UNBOX_ANY,
    ISINST,
    CASTCLASS,

    /* Calls, generics & virtual dispatch */
    CALL,
    CALLVIRT,
    CONSTRAINED_CALLVIRT,
    CALL_NATIVE_VTABLE,

    /* Structured exception handling */
    THROW,
    LEAVE,
    ENDFINALLY,
}

struct CilInsn {
    CilOp op;
    uint  a;     /* primary operand (slot, typeId, methodId, fieldIdx, target pc) */
    uint  b;     /* secondary operand (genericInstId, vtableSlot, argCount) */
    long  imm64; /* 64-bit immediate or f64 bit-pattern */
}

struct MethodDesc {
    uint methodId;
    uint codeStart;
    uint codeLen;
    uint argCount;
    uint localCount;
    uint clauseStart;
    uint clauseCount;
    uint defaultGenericInst;
}

enum MAX_CODE_INSNS = 4096;
enum MAX_METHODS    = 64;
enum MAX_CLAUSES    = 64;

struct CilImage {
    CilInsn[MAX_CODE_INSNS]      code;
    uint                         codeLen;
    MethodDesc[MAX_METHODS]      methods;
    uint                         methodCount;
    ExceptionClause[MAX_CLAUSES] clauses;
    uint                         clauseCount;
}

void imageReset(ref CilImage img) {
    img.codeLen = 0;
    img.methodCount = 0;
    img.clauseCount = 0;
}

uint beginMethod(ref CilImage img, uint argCount, uint localCount, uint defaultGenericInst = 0) {
    uint id = img.methodCount++;
    img.methods[id].methodId = id;
    img.methods[id].codeStart = img.codeLen;
    img.methods[id].codeLen = 0;
    img.methods[id].argCount = argCount;
    img.methods[id].localCount = localCount;
    img.methods[id].clauseStart = img.clauseCount;
    img.methods[id].clauseCount = 0;
    img.methods[id].defaultGenericInst = defaultGenericInst;
    return id;
}

void endMethod(ref CilImage img, uint methodId) {
    img.methods[methodId].codeLen = img.codeLen - img.methods[methodId].codeStart;
    img.methods[methodId].clauseCount = img.clauseCount - img.methods[methodId].clauseStart;
}

/* Emits instruction and returns method-relative PC */
uint emit(ref CilImage img, uint methodId, CilOp op, uint a = 0, uint b = 0, long imm64 = 0) {
    uint absPc = img.codeLen++;
    uint relPc = absPc - img.methods[methodId].codeStart;
    img.code[absPc].op = op;
    img.code[absPc].a = a;
    img.code[absPc].b = b;
    img.code[absPc].imm64 = imm64;
    return relPc;
}

void patchBranch(ref CilImage img, uint methodId, uint relBranchPc, uint relTargetPc) {
    uint absPc = img.methods[methodId].codeStart + relBranchPc;
    img.code[absPc].a = relTargetPc;
}

void addClause(ref CilImage img, ClauseKind kind, uint tryStart, uint tryEnd, uint handlerStart, uint handlerEnd, uint catchTypeId = 0) {
    uint idx = img.clauseCount++;
    img.clauses[idx].kind = kind;
    img.clauses[idx].tryStart = tryStart;
    img.clauses[idx].tryEnd = tryEnd;
    img.clauses[idx].handlerStart = handlerStart;
    img.clauses[idx].handlerEnd = handlerEnd;
    img.clauses[idx].catchTypeId = catchTypeId;
}
