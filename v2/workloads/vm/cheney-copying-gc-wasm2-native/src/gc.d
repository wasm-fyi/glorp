module gc;
import heap;

extern(C) @nogc nothrow:

enum size_t SEMI_SPACE_BYTES = 256u * 1024u;
enum int MAX_ROOTS = 2048;

private __gshared ubyte[SEMI_SPACE_BYTES] g_space0;
private __gshared ubyte[SEMI_SPACE_BYTES] g_space1;

struct CheneyGC {
    ubyte* from_space;
    ubyte* to_space;
    ubyte* alloc_ptr;
    ubyte* alloc_limit;

    void*[MAX_ROOTS] roots;
    int root_top;

    uint flips;
    uint fwd_hits;
    ulong objects_copied;
    ulong bytes_copied;
    ulong bytes_reclaimed;
    ulong total_allocated;
    bool oom;
}

__gshared CheneyGC g_gc;

void gc_init() {
    g_gc.from_space = &g_space0[0];
    g_gc.to_space = &g_space1[0];
    g_gc.alloc_ptr = g_gc.from_space;
    g_gc.alloc_limit = g_gc.from_space + SEMI_SPACE_BYTES;
    g_gc.root_top = 0;
    g_gc.flips = 0;
    g_gc.fwd_hits = 0;
    g_gc.objects_copied = 0;
    g_gc.bytes_copied = 0;
    g_gc.bytes_reclaimed = 0;
    g_gc.total_allocated = 0;
    g_gc.oom = false;
}

int push_root(void* p) {
    if (g_gc.root_top >= MAX_ROOTS) {
        g_gc.oom = true;
        return -1;
    }
    int idx = g_gc.root_top;
    g_gc.roots[idx] = p;
    g_gc.root_top++;
    return idx;
}

void set_root(int idx, void* p) {
    if (idx >= 0 && idx < g_gc.root_top) {
        g_gc.roots[idx] = p;
    }
}

void* get_root(int idx) {
    if (idx >= 0 && idx < g_gc.root_top) {
        return g_gc.roots[idx];
    }
    return null;
}

void pop_roots(int saved_top) {
    g_gc.root_top = saved_top;
}

bool in_from_space(const(void)* p) {
    if (p is null) return true;
    const(ubyte)* b = cast(const(ubyte)*)p;
    return b >= g_gc.from_space && b < g_gc.alloc_ptr;
}

private void* copy_object(void* p, ref ubyte* free_ptr) {
    if (p is null) return null;

    ObjHeader* src = cast(ObjHeader*)p;
    if ((src.hdr & FWD_FLAG) != 0) {
        g_gc.fwd_hits++;
        return *cast(void**)(&src.aux);
    }

    size_t sz = obj_size(src);
    ubyte* dst = free_ptr;
    free_ptr += sz;

    // Copy raw bytes to to_space
    const(ubyte)* sb = cast(const(ubyte)*)p;
    for (size_t i = 0; i < sz; i++) {
        dst[i] = sb[i];
    }

    // Install forwarding pointer in from_space header
    src.hdr |= FWD_FLAG;
    *cast(void**)(&src.aux) = cast(void*)dst;

    g_gc.objects_copied++;
    g_gc.bytes_copied += sz;
    return cast(void*)dst;
}

void gc_collect() {
    ubyte* scan_ptr = g_gc.to_space;
    ubyte* free_ptr = g_gc.to_space;
    size_t prev_used = cast(size_t)(g_gc.alloc_ptr - g_gc.from_space);

    // 1. Copy all root objects into to_space
    for (int i = 0; i < g_gc.root_top; i++) {
        g_gc.roots[i] = copy_object(g_gc.roots[i], free_ptr);
    }

    // 2. Cheney BFS scan loop: scan_ptr chases free_ptr with zero recursion
    while (scan_ptr < free_ptr) {
        ObjHeader* obj = cast(ObjHeader*)scan_ptr;
        uint k = obj.hdr & KIND_MASK;

        if (k == OBJ_PAIR) {
            ObjPair* pr = cast(ObjPair*)obj;
            pr.car = copy_object(pr.car, free_ptr);
            pr.cdr = copy_object(pr.cdr, free_ptr);
        } else if (k == OBJ_RECORD) {
            uint nr = record_refs(obj.hdr);
            void** slots = record_ref_slots(obj);
            for (uint i = 0; i < nr; i++) {
                slots[i] = copy_object(slots[i], free_ptr);
            }
        } else if (k == OBJ_REF_ARRAY) {
            uint len = obj.aux;
            void** slots = ref_array_slots(obj);
            for (uint i = 0; i < len; i++) {
                slots[i] = copy_object(slots[i], free_ptr);
            }
        }
        // OBJ_BYTES has 0 reference slots
        scan_ptr += obj_size(obj);
    }

    size_t live_bytes = cast(size_t)(free_ptr - g_gc.to_space);
    if (prev_used >= live_bytes) {
        g_gc.bytes_reclaimed += (prev_used - live_bytes);
    }

    // 3. Flip semi-spaces
    ubyte* old_from = g_gc.from_space;
    g_gc.from_space = g_gc.to_space;
    g_gc.to_space = old_from;
    g_gc.alloc_ptr = free_ptr;
    g_gc.alloc_limit = g_gc.from_space + SEMI_SPACE_BYTES;
    g_gc.flips++;
}

private void* gc_alloc_raw(size_t sz) {
    if (g_gc.alloc_ptr + sz > g_gc.alloc_limit) {
        gc_collect();
        if (g_gc.alloc_ptr + sz > g_gc.alloc_limit) {
            g_gc.oom = true;
            return null;
        }
    }
    void* p = cast(void*)g_gc.alloc_ptr;
    g_gc.alloc_ptr += sz;
    g_gc.total_allocated += sz;
    return p;
}

ObjPair* alloc_pair(int tag_val, int car_root, int cdr_root) {
    ObjPair* p = cast(ObjPair*)gc_alloc_raw(ObjPair.sizeof);
    if (p is null) return null;
    p.head.hdr = OBJ_PAIR;
    p.head.aux = cast(uint)tag_val;
    p.car = car_root >= 0 ? get_root(car_root) : null;
    p.cdr = cdr_root >= 0 ? get_root(cdr_root) : null;
    return p;
}

ObjHeader* alloc_record(uint n_scalars, uint n_refs, uint rec_id) {
    size_t sz = align8(ObjHeader.sizeof + n_scalars * 4u + n_refs * (void*).sizeof);
    ObjHeader* h = cast(ObjHeader*)gc_alloc_raw(sz);
    if (h is null) return null;
    h.hdr = make_record_hdr(n_scalars, n_refs);
    h.aux = rec_id;
    int* sc = record_scalar_slots(h);
    for (uint i = 0; i < n_scalars; i++) sc[i] = 0;
    void** rf = record_ref_slots(h);
    for (uint i = 0; i < n_refs; i++) rf[i] = null;
    return h;
}

ObjHeader* alloc_ref_array(uint len) {
    size_t sz = align8(ObjHeader.sizeof + len * (void*).sizeof);
    ObjHeader* h = cast(ObjHeader*)gc_alloc_raw(sz);
    if (h is null) return null;
    h.hdr = OBJ_REF_ARRAY;
    h.aux = len;
    void** rf = ref_array_slots(h);
    for (uint i = 0; i < len; i++) rf[i] = null;
    return h;
}

ObjHeader* alloc_bytes(uint len, uint seed) {
    size_t sz = align8(ObjHeader.sizeof + len);
    ObjHeader* h = cast(ObjHeader*)gc_alloc_raw(sz);
    if (h is null) return null;
    h.hdr = OBJ_BYTES;
    h.aux = len;
    ubyte* d = bytes_data(h);
    uint x = seed ^ 0x9E3779B9u;
    for (uint i = 0; i < len; i++) {
        x = x * 1664525u + 1013904223u;
        d[i] = cast(ubyte)(x >> 24);
    }
    return h;
}
