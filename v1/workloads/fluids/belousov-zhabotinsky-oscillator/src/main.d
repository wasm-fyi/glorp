module main;
import bz;

@nogc nothrow:

extern(C) void* memset(void* dst, int val, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    ubyte c = cast(ubyte)val;
    for (size_t i = 0; i < n; i++) d[i] = c;
    return dst;
}

extern(C) void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

private __gshared BZGrid g_bz;

private ulong fnv1a64_u64(ulong h, ulong v) {
    h ^= v;
    return h * 0x100000001b3UL;
}

private ulong f64_bits(double v) {
    return *cast(const(ulong)*)&v;
}

extern(C) ulong benchmark() {
    bz_init(&g_bz);

    bool ping = true;
    const size_t steps = 90;
    for (size_t t = 0; t < steps; t++) {
        bz_step(&g_bz, ping);
        ping = !ping;
    }

    const(double)* fa = ping ? &g_bz.a0[0] : &g_bz.a1[0];
    const(double)* fb = ping ? &g_bz.b0[0] : &g_bz.b1[0];
    const(double)* fc = ping ? &g_bz.c0[0] : &g_bz.c1[0];

    double sum_a = 0.0, sum_b = 0.0, sum_c = 0.0;
    ulong wavefront_cells = 0;
    ulong checksum = 0xcbf29ce484222325UL;

    for (size_t i = 0; i < GRID_N; i++) {
        double a = fa[i];
        double b = fb[i];
        double c = fc[i];
        if (a < 0.0 || a > 1.0 || b < 0.0 || b > 1.0 || c < 0.0 || c > 1.0) {
            return 0xDEAD000500000001UL;
        }
        sum_a += a;
        sum_b += b;
        sum_c += c;
        if (a > 0.25 && b > 0.25) {
            wavefront_cells++;
        }
        checksum = fnv1a64_u64(checksum, f64_bits(a));
        checksum = fnv1a64_u64(checksum, f64_bits(b));
        checksum = fnv1a64_u64(checksum, f64_bits(c));
    }

    if (sum_a <= 10.0 || sum_b <= 10.0 || sum_c <= 10.0 || wavefront_cells == 0) {
        return 0xDEAD000500000002UL;
    }

    checksum = fnv1a64_u64(checksum, wavefront_cells);
    return checksum;
}
