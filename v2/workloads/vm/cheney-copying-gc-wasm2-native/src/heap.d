module heap;

extern(C) @nogc nothrow:

enum uint FWD_FLAG = 0x8000_0000u;
enum uint KIND_MASK = 0x7u;

enum uint OBJ_PAIR      = 1u;
enum uint OBJ_RECORD    = 2u;
enum uint OBJ_REF_ARRAY = 3u;
enum uint OBJ_BYTES     = 4u;

struct ObjHeader {
    uint hdr;
    uint aux; // When forwarded (FWD_FLAG set in from_space), stores void* forwarding pointer!
}

struct ObjPair {
    ObjHeader head;
    void* car;
    void* cdr;
}

// Record layout: ObjHeader (aux = record_id), then int[n_scalars], then void*[n_refs]
// hdr encodes: kind=OBJ_RECORD | (n_scalars << 3) | (n_refs << 16)
uint make_record_hdr(uint n_scalars, uint n_refs) {
    return OBJ_RECORD | ((n_scalars & 0x1FFFu) << 3) | ((n_refs & 0x7FFFu) << 16);
}

uint record_scalars(uint hdr) {
    return (hdr >> 3) & 0x1FFFu;
}

uint record_refs(uint hdr) {
    return (hdr >> 16) & 0x7FFFu;
}

size_t align8(size_t n) {
    return (n + 7u) & ~cast(size_t)7u;
}

size_t obj_size(const(ObjHeader)* h) {
    uint k = h.hdr & KIND_MASK;
    if (k == OBJ_PAIR) {
        return ObjPair.sizeof; // 16 bytes
    } else if (k == OBJ_RECORD) {
        uint ns = record_scalars(h.hdr);
        uint nr = record_refs(h.hdr);
        return align8(ObjHeader.sizeof + ns * 4u + nr * (void*).sizeof);
    } else if (k == OBJ_REF_ARRAY) {
        return align8(ObjHeader.sizeof + h.aux * (void*).sizeof);
    } else {
        // OBJ_BYTES
        return align8(ObjHeader.sizeof + h.aux);
    }
}

void** record_ref_slots(ObjHeader* h) {
    ubyte* base = cast(ubyte*)h;
    uint ns = record_scalars(h.hdr);
    return cast(void**)(base + ObjHeader.sizeof + ns * 4u);
}

int* record_scalar_slots(ObjHeader* h) {
    ubyte* base = cast(ubyte*)h;
    return cast(int*)(base + ObjHeader.sizeof);
}

void** ref_array_slots(ObjHeader* h) {
    ubyte* base = cast(ubyte*)h;
    return cast(void**)(base + ObjHeader.sizeof);
}

ubyte* bytes_data(ObjHeader* h) {
    ubyte* base = cast(ubyte*)h;
    return base + ObjHeader.sizeof;
}
