module metadata;

import types;
import heap;

extern(C):

/* Native runtime vtable function signature dispatched via reference-types funcref table! */
alias NativeVtableFn = long function(ref CilHeap heap, const(ubyte)* payload, uint byteSize, long arg0, long arg1);

enum MAX_FIELDS       = 128;
enum MAX_VTABLE_SLOTS = 256;
enum MAX_GENERIC_INST = 32;
enum MAX_NATIVE_FNS   = 32;

struct Metadata {
    TypeDesc[TID_MAX]               types;
    FieldDesc[MAX_FIELDS]           fields;
    uint                            fieldCount;
    uint[MAX_VTABLE_SLOTS]          methodVtable; /* maps vtable slot -> CIL methodId */
    uint                            vtableLen;
    GenericInst[MAX_GENERIC_INST]   genericInsts;
    uint                            genericInstCount;
    NativeVtableFn[MAX_NATIVE_FNS]  nativeVtable;
    uint                            nativeVtableCount;
    ulong                           vtableDispatches;
}

/* Native vtable implementations invoked through indirect funcref table (`call_indirect`) */
long nativeVec3NormSq(ref CilHeap h, const(ubyte)* p, uint sz, long scale, long bias) {
    int x = readI32LE(p + 0);
    int y = readI32LE(p + 4);
    int z = readI32LE(p + 8);
    long n2 = cast(long)x * x + cast(long)y * y + cast(long)z * z;
    return n2 * scale + bias;
}

long nativeRectArea(ref CilHeap h, const(ubyte)* p, uint sz, long scale, long bias) {
    int x0 = readI32LE(p + 0);
    int y0 = readI32LE(p + 4);
    int x1 = readI32LE(p + 8);
    int y1 = readI32LE(p + 12);
    long w = cast(long)(x1 - x0);
    long ht = cast(long)(y1 - y0);
    if (w < 0) w = -w;
    if (ht < 0) ht = -ht;
    return w * ht * scale + bias;
}

long nativePairCompare(ref CilHeap h, const(ubyte)* p, uint sz, long otherKey, long otherVal) {
    /* Pair<i32, i64> layout: [0..3]=i32 key, [8..15]=i64 val */
    int k = readI32LE(p + 0);
    long v = readI64LE(p + 8);
    if (cast(long)k < otherKey) return -1;
    if (cast(long)k > otherKey) return 1;
    if (v < otherVal) return -1;
    if (v > otherVal) return 1;
    return 0;
}

long nativeLedgerChecksum(ref CilHeap h, const(ubyte)* p, uint sz, long salt, long round) {
    long a = readI64LE(p + 0);
    long b = readI64LE(p + 8);
    long c = readI64LE(p + 16);
    long d = readI64LE(p + 24);
    ulong acc = cast(ulong)(a ^ salt) * 0x9E3779B97F4A7C15UL;
    acc ^= cast(ulong)(b + round) * 0xBF58476D1CE4E5B9UL;
    acc ^= cast(ulong)(c - d) * 0x94D049BB133111EBUL;
    return cast(long)(acc ^ (acc >> 31));
}

long nativeCircleMetric(ref CilHeap h, const(ubyte)* p, uint sz, long mult, long bias) {
    /* CircleShape fields: [0..3]=id, [4..7]=radius */
    int id = readI32LE(p + 0);
    int r  = readI32LE(p + 4);
    return (cast(long)r * r * 31416L / 10000L) * mult + cast(long)id + bias;
}

long nativeRectShapeMetric(ref CilHeap h, const(ubyte)* p, uint sz, long mult, long bias) {
    /* RectShape fields: [0..3]=id, [4..7]=w, [8..11]=h */
    int id = readI32LE(p + 0);
    int w  = readI32LE(p + 4);
    int ht = readI32LE(p + 8);
    return (cast(long)w * ht) * mult + cast(long)id + bias;
}

long nativeTriShapeMetric(ref CilHeap h, const(ubyte)* p, uint sz, long mult, long bias) {
    /* TriangleShape fields: [0..3]=id, [4..7]=base, [8..11]=height */
    int id = readI32LE(p + 0);
    int b  = readI32LE(p + 4);
    int ht = readI32LE(p + 8);
    return ((cast(long)b * ht) / 2L) * mult + cast(long)id + bias;
}

long nativeHashStruct(ref CilHeap h, const(ubyte)* p, uint sz, long seed, long extra) {
    ulong hash = 14695981039346656037UL ^ cast(ulong)seed;
    for (uint i = 0; i < sz; i++) {
        hash ^= cast(ulong)p[i];
        hash *= 1099511628211UL;
    }
    hash ^= cast(ulong)extra;
    hash *= 1099511628211UL;
    return cast(long)hash;
}

private void registerType(ref Metadata md, uint tid, TypeKind kind, uint baseTid, uint byteSize, uint nativeSlot = 0) {
    md.types[tid].typeId = tid;
    md.types[tid].kind = kind;
    md.types[tid].baseTypeId = baseTid;
    md.types[tid].byteSize = byteSize;
    md.types[tid].fieldStart = md.fieldCount;
    md.types[tid].fieldCount = 0;
    md.types[tid].vtableStart = 0;
    md.types[tid].vtableCount = 0;
    md.types[tid].nativeVtableStart = nativeSlot;
}

private void addField(ref Metadata md, uint tid, uint offset, uint size, uint fieldTypeId) {
    uint idx = md.fieldCount++;
    md.fields[idx].offset = offset;
    md.fields[idx].size = size;
    md.fields[idx].fieldTypeId = fieldTypeId;
    md.types[tid].fieldCount++;
}

void setTypeVtable(ref Metadata md, uint tid, uint slot0Method, uint slot1Method) {
    uint start = md.vtableLen;
    md.methodVtable[md.vtableLen++] = slot0Method;
    md.methodVtable[md.vtableLen++] = slot1Method;
    md.types[tid].vtableStart = start;
    md.types[tid].vtableCount = 2;
}

uint registerGenericInst(ref Metadata md, uint defTid, uint arg0, uint arg1, uint concreteTid, uint slot0M, uint slot1M, uint nativeSlot) {
    uint id = md.genericInstCount++;
    md.genericInsts[id].instId = id;
    md.genericInsts[id].genericDefTypeId = defTid;
    md.genericInsts[id].typeArg0 = arg0;
    md.genericInsts[id].typeArg1 = arg1;
    md.genericInsts[id].concreteTypeId = concreteTid;
    md.genericInsts[id].vtableSlot0 = slot0M;
    md.genericInsts[id].vtableSlot1 = slot1M;
    md.genericInsts[id].nativeFnSlot = nativeSlot;
    return id;
}

void metadataInit(ref Metadata md) {
    bulkZeroBytes(&md, cast(uint)Metadata.sizeof);

    /* Populate indirect native vtable (emits Wasm 2.0 funcref table + call_indirect) */
    md.nativeVtable[0] = &nativeHashStruct;
    md.nativeVtable[1] = &nativeVec3NormSq;
    md.nativeVtable[2] = &nativeRectArea;
    md.nativeVtable[3] = &nativePairCompare;
    md.nativeVtable[4] = &nativeLedgerChecksum;
    md.nativeVtable[5] = &nativeCircleMetric;
    md.nativeVtable[6] = &nativeRectShapeMetric;
    md.nativeVtable[7] = &nativeTriShapeMetric;
    md.nativeVtableCount = 8;

    registerType(md, TID_VOID,             TypeKind.Primitive,      0,             0);
    registerType(md, TID_OBJECT,           TypeKind.RefClass,       0,             8);
    registerType(md, TID_I4,               TypeKind.Primitive,      TID_OBJECT,    4);
    registerType(md, TID_I8,               TypeKind.Primitive,      TID_OBJECT,    8);
    registerType(md, TID_R8,               TypeKind.Primitive,      TID_OBJECT,    8);

    /* Exception hierarchy */
    registerType(md, TID_EXCEPTION,        TypeKind.ExceptionClass, TID_OBJECT,    16);
    addField(md, TID_EXCEPTION, 0, 4, TID_I4); /* errorCode */
    addField(md, TID_EXCEPTION, 8, 8, TID_I8); /* payload */

    registerType(md, TID_OVERFLOW_EXC,     TypeKind.ExceptionClass, TID_EXCEPTION, 16);
    addField(md, TID_OVERFLOW_EXC, 0, 4, TID_I4);
    addField(md, TID_OVERFLOW_EXC, 8, 8, TID_I8);

    registerType(md, TID_INVALID_CAST_EXC, TypeKind.ExceptionClass, TID_EXCEPTION, 16);
    addField(md, TID_INVALID_CAST_EXC, 0, 4, TID_I4);
    addField(md, TID_INVALID_CAST_EXC, 8, 8, TID_I8);

    registerType(md, TID_NULL_REF_EXC,     TypeKind.ExceptionClass, TID_EXCEPTION, 16);
    registerType(md, TID_INDEX_OOB_EXC,    TypeKind.ExceptionClass, TID_EXCEPTION, 16);

    /* Value-type structs */
    registerType(md, TID_VEC3_STRUCT,      TypeKind.ValueType,      TID_OBJECT,    12, 1);
    addField(md, TID_VEC3_STRUCT, 0, 4, TID_I4); /* x */
    addField(md, TID_VEC3_STRUCT, 4, 4, TID_I4); /* y */
    addField(md, TID_VEC3_STRUCT, 8, 4, TID_I4); /* z */

    registerType(md, TID_RECT_STRUCT,      TypeKind.ValueType,      TID_OBJECT,    16, 2);
    addField(md, TID_RECT_STRUCT, 0, 4, TID_I4);  /* x0 */
    addField(md, TID_RECT_STRUCT, 4, 4, TID_I4);  /* y0 */
    addField(md, TID_RECT_STRUCT, 8, 4, TID_I4);  /* x1 */
    addField(md, TID_RECT_STRUCT, 12, 4, TID_I4); /* y1 */

    registerType(md, TID_PAIR_I32_I64,     TypeKind.ValueType,      TID_OBJECT,    16, 3);
    addField(md, TID_PAIR_I32_I64, 0, 4, TID_I4); /* key */
    addField(md, TID_PAIR_I32_I64, 8, 8, TID_I8); /* value */

    registerType(md, TID_LEDGER_ENTRY,     TypeKind.ValueType,      TID_OBJECT,    32, 4);
    addField(md, TID_LEDGER_ENTRY, 0,  8, TID_I8); /* accountId */
    addField(md, TID_LEDGER_ENTRY, 8,  8, TID_I8); /* delta */
    addField(md, TID_LEDGER_ENTRY, 16, 8, TID_I8); /* balance */
    addField(md, TID_LEDGER_ENTRY, 24, 8, TID_I8); /* epoch */

    /* Reference class hierarchy: Shape -> CircleShape / RectShape / TriangleShape */
    registerType(md, TID_ISHAPE,           TypeKind.Interface,      0,             0);
    registerType(md, TID_SHAPE_BASE,       TypeKind.RefClass,       TID_OBJECT,    16, 0);
    addField(md, TID_SHAPE_BASE, 0, 4, TID_I4); /* id */

    registerType(md, TID_CIRCLE_SHAPE,     TypeKind.RefClass,       TID_SHAPE_BASE, 16, 5);
    addField(md, TID_CIRCLE_SHAPE, 0, 4, TID_I4); /* id */
    addField(md, TID_CIRCLE_SHAPE, 4, 4, TID_I4); /* radius */

    registerType(md, TID_RECT_SHAPE,       TypeKind.RefClass,       TID_SHAPE_BASE, 16, 6);
    addField(md, TID_RECT_SHAPE, 0, 4, TID_I4); /* id */
    addField(md, TID_RECT_SHAPE, 4, 4, TID_I4); /* width */
    addField(md, TID_RECT_SHAPE, 8, 4, TID_I4); /* height */

    registerType(md, TID_TRI_SHAPE,        TypeKind.RefClass,       TID_SHAPE_BASE, 16, 7);
    addField(md, TID_TRI_SHAPE, 0, 4, TID_I4); /* id */
    addField(md, TID_TRI_SHAPE, 4, 4, TID_I4); /* base */
    addField(md, TID_TRI_SHAPE, 8, 4, TID_I4); /* height */

    /* Array types */
    registerType(md, TID_OBJ_ARRAY,        TypeKind.ArrayType,      TID_OBJECT,    4);
    registerType(md, TID_PAIR_ARRAY,       TypeKind.ArrayType,      TID_OBJECT,    16);
    registerType(md, TID_I4_ARRAY,         TypeKind.ArrayType,      TID_OBJECT,    4);
}

bool isAssignableTo(const ref Metadata md, uint actualTid, uint targetTid) {
    if (actualTid == targetTid || targetTid == TID_OBJECT) return true;
    uint cur = actualTid;
    for (uint depth = 0; depth < 8 && cur != 0; depth++) {
        if (cur == targetTid) return true;
        cur = md.types[cur].baseTypeId;
    }
    return false;
}

pragma(inline, false)
long invokeNativeVtable(ref Metadata md, ref CilHeap h, uint slot, const(ubyte)* payload, uint byteSize, long arg0, long arg1) {
    md.vtableDispatches++;
    uint idx = slot % md.nativeVtableCount;
    NativeVtableFn fn = md.nativeVtable[idx];
    return fn(h, payload, byteSize, arg0, arg1);
}
