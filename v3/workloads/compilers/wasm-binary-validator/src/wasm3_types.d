module wasm3_types;

extern(C) nothrow @nogc {
    void glorp_heap_reset();
    void* glorp_malloc(size_t size);
    ulong XXH64(const void* input, size_t length, ulong seed);

    void rt_begin_module(int max_types);
    int rt_add_type(int id, int kind, int is_final, int super_idx,
                    int rec_id, int n_params, int n_results, const int* sig_ptr);
    void rt_begin_func(int fn_type_idx);
    void rt_push_ctrl(int kind, int n_res, const int* res_ptr);
    int rt_pop_ctrl();
    void rt_push_val(int ty);
    void rt_set_unreachable();
    int rt_pop_val(int expected);
    int rt_check_op(int handler_id, int a0, int a1, int a2);
    int rt_last_diag();
}

enum ValType : int {
    Unk = 0,
    I32 = 1,
    I64 = 2,
    F32 = 3,
    F64 = 4,
    V128 = 5,
    FuncRef = 6,
    ExternRef = 7,
    ExnRef = 8,
}

enum SecId : ubyte {
    Custom = 0,
    Type = 1,
    Import = 2,
    Function = 3,
    Table = 4,
    Memory = 5,
    Global = 6,
    Export = 7,
    Start = 8,
    Element = 9,
    Code = 10,
    Data = 11,
    DataCount = 12,
    Tag = 13,
}

struct ModuleBuf {
    ubyte* data;
    uint len;
    uint cap;
    int expected_rc; // 0 = valid, <0 = expected error code
}

nothrow @nogc:

void bufInit(ref ModuleBuf b, uint cap, int expected_rc) {
    b.data = cast(ubyte*)glorp_malloc(cap);
    b.len = 0;
    b.cap = cap;
    b.expected_rc = expected_rc;
}

void emitU8(ref ModuleBuf b, ubyte v) {
    if (b.len < b.cap) {
        b.data[b.len++] = v;
    }
}

void emitHeader(ref ModuleBuf b) {
    emitU8(b, 0x00); emitU8(b, 0x61); emitU8(b, 0x73); emitU8(b, 0x6d);
    emitU8(b, 0x01); emitU8(b, 0x00); emitU8(b, 0x00); emitU8(b, 0x00);
}

void emitULEB(ref ModuleBuf b, uint v) {
    do {
        ubyte byte_ = cast(ubyte)(v & 0x7f);
        v >>= 7;
        if (v != 0) byte_ |= 0x80;
        emitU8(b, byte_);
    } while (v != 0);
}

void emitSLEB(ref ModuleBuf b, long v) {
    bool more = true;
    while (more) {
        ubyte byte_ = cast(ubyte)(v & 0x7f);
        v >>= 7;
        bool signBit = (byte_ & 0x40) != 0;
        if ((v == 0 && !signBit) || (v == -1 && signBit)) {
            more = false;
        } else {
            byte_ |= 0x80;
        }
        emitU8(b, byte_);
    }
}

void emitSection(ref ModuleBuf b, ubyte secId, const ubyte* payload, uint plen) {
    emitU8(b, secId);
    emitULEB(b, plen);
    for (uint i = 0; i < plen; i++) {
        emitU8(b, payload[i]);
    }
}
