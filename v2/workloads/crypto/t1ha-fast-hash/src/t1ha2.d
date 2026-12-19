module t1ha2;

import core.simd;
import ldc.intrinsics;

@nogc nothrow:

extern(C) void* memcpy(void* dst, const(void)* src, size_t n);

// Positive Technologies t1ha2 prime constants
enum ulong PRIME_0 = 0xEC99BF0D8372CAABUL;
enum ulong PRIME_1 = 0x82434FE90EDCEF39UL;
enum ulong PRIME_2 = 0xD4F06DB99D67BE4BUL;
enum ulong PRIME_3 = 0xBD9CACC22C6E9571UL;
enum ulong PRIME_4 = 0x9C06FAF4D023E3ABUL;
enum ulong PRIME_5 = 0xC060724A8424F345UL;
enum ulong PRIME_6 = 0xCB5AF53AE3AAAC31UL;

struct T1ha128 {
    ulong lo;
    ulong hi;
}

struct T1ha2State {
    ulong a, b, c, d;
}

struct T1ha2Ctx {
    T1ha2State state;
    ulong totalBytes;
    ubyte[32] buf;
    size_t bufLen;
}

pragma(inline, true)
private ulong rot64(ulong v, uint s) {
    return (v >> s) | (v << (64 - s));
}

pragma(inline, true)
private ulong fetch64(const(ubyte)* p) {
    return cast(ulong)p[0] |
           (cast(ulong)p[1] << 8) |
           (cast(ulong)p[2] << 16) |
           (cast(ulong)p[3] << 24) |
           (cast(ulong)p[4] << 32) |
           (cast(ulong)p[5] << 40) |
           (cast(ulong)p[6] << 48) |
           (cast(ulong)p[7] << 56);
}

pragma(inline, true)
private ulong fetch32(const(ubyte)* p) {
    return cast(ulong)p[0] |
           (cast(ulong)p[1] << 8) |
           (cast(ulong)p[2] << 16) |
           (cast(ulong)p[3] << 24);
}

// Tail loader for 1..7 bytes utilizing Wasm sign-extension & unaligned tail assembly
pragma(inline, true)
private ulong fetchTail(const(ubyte)* p, size_t len) {
    ulong r = 0;
    final switch (len & 7) {
        case 7:
            r = cast(ulong)p[6] << 48;
            goto case 6;
        case 6:
            r |= cast(ulong)p[5] << 40;
            goto case 5;
        case 5:
            r |= cast(ulong)p[4] << 32;
            goto case 4;
        case 4:
            r |= fetch32(p);
            break;
        case 3:
            r = cast(ulong)p[2] << 16;
            goto case 2;
        case 2:
            r |= cast(ulong)p[0] | (cast(ulong)p[1] << 8);
            break;
        case 1:
            // Intentional sign-extension folded with bias mask to exercise Wasm2 sign-extension opcodes
            long sx = cast(long)cast(byte)p[0];
            r = (cast(ulong)sx) & 0xffUL;
            break;
        case 0:
            break;
    }
    return r;
}

// 64x64 -> 128-bit unsigned multiplication without compiler runtime __multi3 dependency
pragma(inline, true)
private void mul64x64(ulong u, ulong v, ulong* lo, ulong* hi) {
    ulong u0 = u & 0xffffffffUL;
    ulong u1 = u >> 32;
    ulong v0 = v & 0xffffffffUL;
    ulong v1 = v >> 32;

    ulong w0 = u0 * v0;
    ulong t = u1 * v0 + (w0 >> 32);
    ulong w1 = t & 0xffffffffUL;
    ulong w2 = t >> 32;
    w1 += u0 * v1;
    *hi = u1 * v1 + w2 + (w1 >> 32);
    *lo = u * v;
}

pragma(inline, true)
private ulong mux64(ulong v, ulong prime) {
    ulong lo, hi;
    mul64x64(v, prime, &lo, &hi);
    return lo ^ hi;
}

pragma(inline, true)
private void mixup64(ulong* a, ulong* b, ulong v, ulong prime) {
    ulong lo, hi;
    mul64x64(*b + v, prime, &lo, &hi);
    *a ^= hi;
    *b += lo;
}

pragma(inline, true)
private void initAb(T1ha2State* s, ulong seed, size_t len) {
    s.a = seed;
    s.b = cast(ulong)len;
}

pragma(inline, true)
private void initCd(T1ha2State* s, ulong seed, size_t len) {
    s.c = rot64(cast(ulong)len, 17) + seed;
    s.d = cast(ulong)len ^ rot64(seed, 17);
}

pragma(inline, true)
private void updateAbcd(T1ha2State* s, const(ubyte)* p) {
    ulong w0 = fetch64(p + 0);
    ulong w1 = fetch64(p + 8);
    ulong w2 = fetch64(p + 16);
    ulong w3 = fetch64(p + 24);

    ulong d02 = w0 ^ rot64(w2 + s.d, 17);
    ulong c13 = w1 ^ rot64(w3 + s.c, 17);
    s.d -= s.b ^ rot64(w1, 31);
    s.c += s.a ^ rot64(w0, 41);
    s.b ^= PRIME_0 * (c13 + w2);
    s.a ^= PRIME_1 * (d02 + w3);
}

pragma(inline, true)
private void squashCd(T1ha2State* s) {
    s.a ^= PRIME_6 * (s.c + rot64(s.d, 23));
    s.b ^= PRIME_5 * (rot64(s.c, 19) + s.d);
}

pragma(inline, true)
private void tailAb(T1ha2State* s, const(ubyte)* p, size_t len) {
    final switch ((len + 7) >> 3) {
        case 4:
            mixup64(&s.a, &s.b, fetch64(p), PRIME_4);
            p += 8;
            len -= 8;
            goto case 3;
        case 3:
            mixup64(&s.b, &s.a, fetch64(p), PRIME_3);
            p += 8;
            len -= 8;
            goto case 2;
        case 2:
            mixup64(&s.a, &s.b, fetch64(p), PRIME_2);
            p += 8;
            len -= 8;
            goto case 1;
        case 1:
            ulong last = (len >= 8) ? fetch64(p) : fetchTail(p, len);
            mixup64(&s.b, &s.a, last, PRIME_1);
            break;
        case 0:
            break;
    }
}

pragma(inline, true)
private ulong final64(ulong a, ulong b) {
    ulong r = (a + rot64(b, 41)) * PRIME_0;
    r ^= rot64(r, 27);
    r += (rot64(a, 23) + b) * PRIME_6;
    return mux64(r, PRIME_5) ^ a ^ b;
}

pragma(inline, true)
private T1ha128 final128(ulong a, ulong b) {
    mixup64(&a, &b, rot64(a, 41), PRIME_1);
    mixup64(&b, &a, rot64(b, 23), PRIME_2);
    mixup64(&a, &b, rot64(a, 19), PRIME_3);
    T1ha128 res;
    res.lo = final64(a, b);
    res.hi = mux64(a ^ rot64(b, 31), PRIME_4) ^ mux64(b + rot64(a, 13), PRIME_5);
    return res;
}

ulong t1ha2Atonce(const(ubyte)* data, size_t len, ulong seed) {
    T1ha2State s;
    initAb(&s, seed, len);
    if (len > 32) {
        initCd(&s, seed, len);
        size_t pos = 0;
        while (pos + 32 <= len) {
            updateAbcd(&s, data + pos);
            pos += 32;
        }
        squashCd(&s);
        tailAb(&s, data + pos, len - pos);
    } else {
        tailAb(&s, data, len);
    }
    return final64(s.a, s.b);
}

T1ha128 t1ha2Atonce128(const(ubyte)* data, size_t len, ulong seed) {
    T1ha2State s;
    initAb(&s, seed, len);
    if (len > 32) {
        initCd(&s, seed, len);
        size_t pos = 0;
        while (pos + 32 <= len) {
            updateAbcd(&s, data + pos);
            pos += 32;
        }
        squashCd(&s);
        tailAb(&s, data + pos, len - pos);
    } else {
        tailAb(&s, data, len);
    }
    return final128(s.a, s.b);
}

void t1ha2Init(T1ha2Ctx* ctx, ulong seed_x, ulong seed_y) {
    ctx.state.a = seed_x;
    ctx.state.b = seed_y;
    ctx.state.c = rot64(seed_y, 17) + seed_x;
    ctx.state.d = seed_y ^ rot64(seed_x, 17);
    ctx.totalBytes = 0;
    ctx.bufLen = 0;
}

void t1ha2Update(T1ha2Ctx* ctx, const(ubyte)* data, size_t len) {
    ctx.totalBytes += cast(ulong)len;
    size_t pos = 0;
    if (ctx.bufLen > 0) {
        size_t need = 32 - ctx.bufLen;
        size_t take = len < need ? len : need;
        memcpy(ctx.buf.ptr + ctx.bufLen, data, take);
        ctx.bufLen += take;
        pos += take;
        if (ctx.bufLen == 32) {
            updateAbcd(&ctx.state, ctx.buf.ptr);
            ctx.bufLen = 0;
        }
    }
    while (pos + 32 <= len) {
        updateAbcd(&ctx.state, data + pos);
        pos += 32;
    }
    if (pos < len) {
        size_t rem = len - pos;
        memcpy(ctx.buf.ptr, data + pos, rem);
        ctx.bufLen = rem;
    }
}

T1ha128 t1ha2Final128(T1ha2Ctx* ctx) {
    T1ha2State s = ctx.state;
    squashCd(&s);
    s.b ^= ctx.totalBytes;
    if (ctx.bufLen > 0) {
        tailAb(&s, ctx.buf.ptr, ctx.bufLen);
    }
    return final128(s.a, s.b);
}

// SIMD128 2x64-bit accumulator fold combining four 128-bit digests in parallel
pragma(inline, false)
ulong simdFoldDigests(const(T1ha128)* digests, size_t count) {
    ulong2 acc = [0x9e3779b97f4a7c15UL, 0xbf58476d1ce4e5b9UL];
    ulong2 mask = [0x94d049bb133111ebUL, 0xd6e8feb86659fd93UL];
    for (size_t i = 0; i < count; i++) {
        ulong2 v;
        v[0] = digests[i].lo;
        v[1] = digests[i].hi;
        acc ^= v;
        acc = (acc << 13) | (acc >> 51);
        acc += mask;
    }
    return acc[0] ^ acc[1];
}
