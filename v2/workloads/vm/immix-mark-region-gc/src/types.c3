module types;

const uint BLOCK_BYTES    = 32768; // 32 KB Immix block
const uint LINE_BYTES     = 128;   // 128 B Immix line
const uint LINES_PER_BLK  = 256;   // 32768 / 128
const uint MAX_BLOCKS     = 48;    // 1.5 MB managed Immix heap
const uint MAX_TYPE_DESCS = 8;

// Block states
const char BLK_FREE           = 0;
const char BLK_NURSERY        = 1;
const char BLK_RECYCLABLE     = 2;
const char BLK_FULL           = 3;
const char BLK_EVAC_CANDIDATE = 4;

// Object header flags
const char FLAG_MARKED    = 1;
const char FLAG_NURSERY   = 2;
const char FLAG_FORWARDED = 4;
const char FLAG_IN_REMSET = 8;

// Object type tags
const ushort TY_BLOB      = 0;
const ushort TY_BINNODE   = 1;
const ushort TY_CLOSURE   = 2;
const ushort TY_PTR_ARRAY = 3;

struct ObjHeader {
    uint   size;       // aligned byte size >= 16
    ushort type_tag;   // TY_*
    char   flags;      // FLAG_*
    char   epoch;
    uptr   fwd_ptr;    // forwarding address during evacuation (0 if none)
    uint   val_id;     // payload identity / tag for verification
}

struct BinNode {
    ObjHeader hdr;
    ObjHeader* left;
    ObjHeader* right;
    ulong weight;
}

struct ClosureEnv {
    ObjHeader hdr;
    ObjHeader* parent_env;
    ObjHeader* fn_code;
    uint num_upvals;
    uint pad;
    ObjHeader*[4] upvals;
}

struct PtrArray {
    ObjHeader hdr;
    uint len;
    uint cap;
    // followed inline by ObjHeader*[cap]
}

struct BlobObj {
    ObjHeader hdr;
    ulong seed;
    ulong checksum;
}

const uint BLOB_SIZE          = 32; // ObjHeader(16) + 2*ulong(16)
const uint BINNODE_SIZE       = 32; // ObjHeader(16) + 2*ptr(8) + ulong(8)
const uint CLOSURE_SIZE       = 48; // ObjHeader(16) + 2*ptr(8) + 2*uint(8) + 4*ptr(16)
const uint PTR_ARRAY_HDR_SIZE = 24; // ObjHeader(16) + 2*uint(8)
const uint UPTR_SIZE          = 4;  // wasm32 32-bit pointer

struct BlockMeta {
    char state;
    char gen;           // 0 = nursery, 1 = mature
    ushort marked_lines;
    ushort holes;
    ushort alloc_count;
    char[LINES_PER_BLK] line_marks;
}

struct ImmixBlockData {
    char[BLOCK_BYTES] bytes;
}

// Indirect function pointer types (Wasm reference-types call_indirect!)
alias TraceSlotFn = fn void(void* gc_ctx, ObjHeader** slot);
alias TraceObjFn  = fn void(void* gc_ctx, ObjHeader* obj, TraceSlotFn visitor);
alias HashObjFn   = fn ulong(ObjHeader* obj);

struct TypeDesc {
    ushort tag;
    TraceObjFn trace_fn;
    HashObjFn  hash_fn;
}

fn uint align16(uint n) @inline {
    return (n + 15) & ~15u;
}
