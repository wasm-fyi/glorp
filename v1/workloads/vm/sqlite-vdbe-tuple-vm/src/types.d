module types;

extern(C) @nogc nothrow:

void* memcpy(void* dst, const(void)* src, size_t n) {
    auto d = cast(ubyte*)dst;
    auto s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

void* memset(void* dst, int val, size_t n) {
    auto d = cast(ubyte*)dst;
    ubyte b = cast(ubyte)val;
    for (size_t i = 0; i < n; i++) d[i] = b;
    return dst;
}

void* memmove(void* dst, const(void)* src, size_t n) {
    auto d = cast(ubyte*)dst;
    auto s = cast(const(ubyte)*)src;
    if (d < s) {
        for (size_t i = 0; i < n; i++) d[i] = s[i];
    } else if (d > s) {
        for (size_t i = n; i > 0; i--) d[i - 1] = s[i - 1];
    }
    return dst;
}

enum MemType : ubyte {
    Null = 0,
    Int  = 1,
    Real = 2,
    Str  = 3,
    Blob = 4,
}

struct Mem {
    MemType type;
    long i;
    double r;
    uint off;
    uint len;
}

enum uint STR_ARENA_CAP = 65536;
enum uint REC_ARENA_CAP = 262144;

struct Arenas {
    ubyte[STR_ARENA_CAP] str_buf;
    uint str_used;
    ubyte[REC_ARENA_CAP] rec_buf;
    uint rec_used;
}

__gshared Arenas g_arenas;

void arenas_reset() {
    g_arenas.str_used = 0;
    g_arenas.rec_used = 0;
}

uint arena_alloc_str(const(char)* s, uint len) {
    if (g_arenas.str_used + len > STR_ARENA_CAP) return 0;
    uint off = g_arenas.str_used;
    for (uint k = 0; k < len; k++) {
        g_arenas.str_buf[off + k] = cast(ubyte)s[k];
    }
    g_arenas.str_used += len;
    return off;
}

Mem mem_null() {
    Mem m;
    m.type = MemType.Null;
    m.i = 0;
    m.r = 0.0;
    m.off = 0;
    m.len = 0;
    return m;
}

Mem mem_int(long v) {
    Mem m;
    m.type = MemType.Int;
    m.i = v;
    m.r = 0.0;
    m.off = 0;
    m.len = 0;
    return m;
}

Mem mem_real(double v) {
    Mem m;
    m.type = MemType.Real;
    m.i = 0;
    m.r = v;
    m.off = 0;
    m.len = 0;
    return m;
}

Mem mem_str(uint off, uint len) {
    Mem m;
    m.type = MemType.Str;
    m.i = 0;
    m.r = 0.0;
    m.off = off;
    m.len = len;
    return m;
}

double mem_as_real(const(Mem)* m) {
    if (m.type == MemType.Real) return m.r;
    if (m.type == MemType.Int) return cast(double)m.i;
    return 0.0;
}

long mem_as_int(const(Mem)* m) {
    if (m.type == MemType.Int) return m.i;
    if (m.type == MemType.Real) return cast(long)m.r;
    return 0;
}

private int storage_rank(MemType t) {
    final switch (t) {
        case MemType.Null: return 0;
        case MemType.Int:  return 1;
        case MemType.Real: return 1;
        case MemType.Str:  return 2;
        case MemType.Blob: return 3;
    }
}

// SQLite storage-class & numeric-affinity comparison
int mem_cmp(const(Mem)* a, const(Mem)* b) {
    int ra = storage_rank(a.type);
    int rb = storage_rank(b.type);
    if (ra != rb) return ra < rb ? -1 : 1;

    if (ra == 0) return 0; // both NULL
    if (ra == 1) {
        if (a.type == MemType.Int && b.type == MemType.Int) {
            if (a.i < b.i) return -1;
            if (a.i > b.i) return 1;
            return 0;
        }
        double da = mem_as_real(a);
        double db = mem_as_real(b);
        if (da < db) return -1;
        if (da > db) return 1;
        return 0;
    }

    uint minlen = a.len < b.len ? a.len : b.len;
    for (uint i = 0; i < minlen; i++) {
        ubyte ca = g_arenas.str_buf[a.off + i];
        ubyte cb = g_arenas.str_buf[b.off + i];
        if (ca != cb) return ca < cb ? -1 : 1;
    }
    if (a.len < b.len) return -1;
    if (a.len > b.len) return 1;
    return 0;
}

// Compact binary tuple record serialization into g_arenas.rec_buf:
// Format: [u16 num_cols] [u8 type_0 .. type_{n-1}] [col payloads...]
struct RecRef {
    uint off;
    uint len;
}

private void write_u16(ubyte* p, ushort v) {
    p[0] = cast(ubyte)(v & 0xFF);
    p[1] = cast(ubyte)((v >> 8) & 0xFF);
}

private ushort read_u16(const(ubyte)* p) {
    return cast(ushort)(cast(ushort)p[0] | (cast(ushort)p[1] << 8));
}

private void write_u32(ubyte* p, uint v) {
    p[0] = cast(ubyte)(v & 0xFF);
    p[1] = cast(ubyte)((v >> 8) & 0xFF);
    p[2] = cast(ubyte)((v >> 16) & 0xFF);
    p[3] = cast(ubyte)((v >> 24) & 0xFF);
}

private uint read_u32(const(ubyte)* p) {
    return cast(uint)p[0] | (cast(uint)p[1] << 8) | (cast(uint)p[2] << 16) | (cast(uint)p[3] << 24);
}

private void write_u64(ubyte* p, ulong v) {
    for (uint i = 0; i < 8; i++) p[i] = cast(ubyte)((v >> (i * 8)) & 0xFFUL);
}

private ulong read_u64(const(ubyte)* p) {
    ulong v = 0;
    for (uint i = 0; i < 8; i++) v |= cast(ulong)p[i] << (i * 8);
    return v;
}

RecRef encode_record(const(Mem)* cols, uint ncols) {
    RecRef rr;
    rr.off = 0;
    rr.len = 0;
    uint needed = 2 + ncols;
    for (uint c = 0; c < ncols; c++) {
        final switch (cols[c].type) {
            case MemType.Null: break;
            case MemType.Int:  needed += 8; break;
            case MemType.Real: needed += 8; break;
            case MemType.Str:
            case MemType.Blob: needed += 8; break; // (off, len)
        }
    }
    if (g_arenas.rec_used + needed > REC_ARENA_CAP) return rr;
    uint start = g_arenas.rec_used;
    ubyte* dst = &g_arenas.rec_buf[start];
    write_u16(dst, cast(ushort)ncols);
    uint pos = 2 + ncols;
    for (uint c = 0; c < ncols; c++) {
        dst[2 + c] = cast(ubyte)cols[c].type;
        final switch (cols[c].type) {
            case MemType.Null:
                break;
            case MemType.Int:
                write_u64(dst + pos, cast(ulong)cols[c].i);
                pos += 8;
                break;
            case MemType.Real: {
                ulong bits = *cast(const(ulong)*)(&cols[c].r);
                write_u64(dst + pos, bits);
                pos += 8;
                break;
            }
            case MemType.Str:
            case MemType.Blob:
                write_u32(dst + pos, cols[c].off);
                write_u32(dst + pos + 4, cols[c].len);
                pos += 8;
                break;
        }
    }
    g_arenas.rec_used += pos;
    rr.off = start;
    rr.len = pos;
    return rr;
}

Mem decode_record_col(RecRef rr, uint col_idx) {
    if (rr.len < 2) return mem_null();
    const(ubyte)* src = &g_arenas.rec_buf[rr.off];
    uint ncols = read_u16(src);
    if (col_idx >= ncols) return mem_null();

    uint pos = 2 + ncols;
    for (uint c = 0; c < col_idx; c++) {
        MemType t = cast(MemType)src[2 + c];
        if (t != MemType.Null) pos += 8;
    }
    MemType target_t = cast(MemType)src[2 + col_idx];
    Mem out_m = mem_null();
    out_m.type = target_t;
    final switch (target_t) {
        case MemType.Null:
            break;
        case MemType.Int:
            out_m.i = cast(long)read_u64(src + pos);
            break;
        case MemType.Real: {
            ulong bits = read_u64(src + pos);
            out_m.r = *cast(double*)(&bits);
            break;
        }
        case MemType.Str:
        case MemType.Blob:
            out_m.off = read_u32(src + pos);
            out_m.len = read_u32(src + pos + 4);
            break;
    }
    return out_m;
}

enum AggFunc : ubyte {
    Count = 0,
    Sum   = 1,
    Min   = 2,
    Max   = 3,
    Avg   = 4,
}

struct AggAcc {
    ulong count;
    long sum_i;
    double sum_r;
    bool has_real;
    bool has_best;
    Mem best;
}

void agg_reset(AggAcc* a) {
    a.count = 0;
    a.sum_i = 0;
    a.sum_r = 0.0;
    a.has_real = false;
    a.has_best = false;
    a.best = mem_null();
}

void agg_step(AggAcc* a, AggFunc fn, const(Mem)* val) {
    if (fn == AggFunc.Count) {
        if (val == null || val.type != MemType.Null) a.count++;
        return;
    }
    if (val == null || val.type == MemType.Null) return;
    a.count++;

    if (fn == AggFunc.Sum || fn == AggFunc.Avg) {
        if (val.type == MemType.Real || a.has_real) {
            if (!a.has_real) {
                a.sum_r = cast(double)a.sum_i;
                a.has_real = true;
            }
            a.sum_r += mem_as_real(val);
        } else if (val.type == MemType.Int) {
            a.sum_i += val.i;
        }
    } else if (fn == AggFunc.Min) {
        if (!a.has_best || mem_cmp(val, &a.best) < 0) {
            a.best = *val;
            a.has_best = true;
        }
    } else if (fn == AggFunc.Max) {
        if (!a.has_best || mem_cmp(val, &a.best) > 0) {
            a.best = *val;
            a.has_best = true;
        }
    }
}

Mem agg_final(const(AggAcc)* a, AggFunc fn) {
    final switch (fn) {
        case AggFunc.Count:
            return mem_int(cast(long)a.count);
        case AggFunc.Sum:
            if (a.count == 0) return mem_null();
            return a.has_real ? mem_real(a.sum_r) : mem_int(a.sum_i);
        case AggFunc.Avg:
            if (a.count == 0) return mem_null();
            return mem_real((a.has_real ? a.sum_r : cast(double)a.sum_i) / cast(double)a.count);
        case AggFunc.Min:
        case AggFunc.Max:
            return a.has_best ? a.best : mem_null();
    }
}

ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 1099511628211UL;
    }
    return h;
}

ulong hash_mem(ulong h, const(Mem)* m) {
    h = fnv1a64_u64(h, cast(ulong)m.type);
    final switch (m.type) {
        case MemType.Null:
            return h;
        case MemType.Int:
            return fnv1a64_u64(h, cast(ulong)m.i);
        case MemType.Real: {
            ulong bits = *cast(const(ulong)*)(&m.r);
            return fnv1a64_u64(h, bits);
        }
        case MemType.Str:
        case MemType.Blob:
            h = fnv1a64_u64(h, cast(ulong)m.len);
            for (uint i = 0; i < m.len; i++) {
                h ^= cast(ulong)g_arenas.str_buf[m.off + i];
                h *= 1099511628211UL;
            }
            return h;
    }
}

ulong splitmix64(ulong* state) {
    ulong z = (*state += 0x9e3779b97f4a7c15UL);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}
