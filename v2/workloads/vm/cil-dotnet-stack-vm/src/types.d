module types;

extern(C):

enum StackKind : ubyte {
    Empty       = 0,
    I4          = 1,
    I8          = 2,
    R8          = 3,
    ObjRef      = 4,
    ValueStruct = 5,
    ManagedPtr  = 6,
}

enum TypeKind : ubyte {
    Primitive      = 0,
    ValueType      = 1,
    RefClass       = 2,
    Interface      = 3,
    ExceptionClass = 4,
    ArrayType      = 5,
}

enum PtrTarget : ubyte {
    LocalSlot  = 0,
    ArgSlot    = 1,
    HeapOffset = 2,
}

/* Well-known built-in & workload Type IDs */
enum : uint {
    TID_VOID                = 0,
    TID_OBJECT              = 1,
    TID_I4                  = 2,
    TID_I8                  = 3,
    TID_R8                  = 4,
    TID_EXCEPTION           = 5,
    TID_OVERFLOW_EXC        = 6,
    TID_INVALID_CAST_EXC    = 7,
    TID_NULL_REF_EXC        = 8,
    TID_INDEX_OOB_EXC       = 9,
    TID_VEC3_STRUCT         = 10, /* ValueType: 3 x i32 (12 bytes) */
    TID_RECT_STRUCT         = 11, /* ValueType: 4 x i32 (16 bytes) */
    TID_PAIR_I32_I64        = 12, /* GenericInst ValueType Pair<i32, i64> (16 bytes) */
    TID_LEDGER_ENTRY        = 13, /* ValueType: 4 x i64 (32 bytes) */
    TID_ISHAPE              = 14, /* Interface */
    TID_SHAPE_BASE          = 15, /* RefClass */
    TID_CIRCLE_SHAPE        = 16, /* RefClass : Shape */
    TID_RECT_SHAPE          = 17, /* RefClass : Shape */
    TID_TRI_SHAPE           = 18, /* RefClass : Shape */
    TID_OBJ_ARRAY           = 19, /* ArrayType of ObjRef */
    TID_PAIR_ARRAY          = 20, /* ArrayType of Pair<i32, i64> */
    TID_I4_ARRAY            = 21, /* ArrayType of i32 */
    TID_MAX                 = 32,
}

struct EvalSlot {
    StackKind kind;
    PtrTarget ptrTarget;
    ushort    structSize;
    uint      typeId;
    uint      genericInstId;
    uint      ptrIndex;     /* local/arg index or heap byte offset */
    uint      ptrSubOffset; /* interior field byte offset */
    long      i64Val;       /* holds I4 (sign-extended), I8, or ObjRef handle */
    double    r8Val = 0.0;
    ubyte[32] structBytes;  /* inline value-type struct payload */
}

struct FieldDesc {
    uint offset;
    uint size;
    uint fieldTypeId;
}

struct TypeDesc {
    uint     typeId;
    TypeKind kind;
    uint     baseTypeId;
    uint     byteSize;
    uint     fieldStart;
    uint     fieldCount;
    uint     vtableStart;
    uint     vtableCount;
    uint     nativeVtableStart;
}

struct GenericInst {
    uint instId;
    uint genericDefTypeId;
    uint typeArg0;
    uint typeArg1;
    uint concreteTypeId;
    uint vtableSlot0; /* specialized method id for slot 0 */
    uint vtableSlot1; /* specialized method id for slot 1 */
    uint nativeFnSlot;
}

enum ClauseKind : ubyte {
    Catch   = 0,
    Finally = 1,
    Fault   = 2,
}

struct ExceptionClause {
    ClauseKind kind;
    uint       tryStart;
    uint       tryEnd;       /* exclusive */
    uint       handlerStart;
    uint       handlerEnd;   /* exclusive */
    uint       catchTypeId;  /* only for Catch */
}
