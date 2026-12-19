module mem;

fn void* memcpy(void* dst, void* src, usz n) @export("memcpy") {
    char* d = (char*)dst;
    char* s = (char*)src;
    for (usz i = 0; i < n; i++) {
        d[i] = s[i];
    }
    return dst;
}

fn void* memset(void* dst, int val, usz n) @export("memset") {
    char* d = (char*)dst;
    char c = (char)val;
    for (usz i = 0; i < n; i++) {
        d[i] = c;
    }
    return dst;
}

fn ulong splitmix64(ulong* state) {
    *state += 0x9e3779b97f4a7c15;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn double rand_signed(ulong* state) {
    ulong r = splitmix64(state) >> 11;
    return (double)r * (2.0 / 9007199254740992.0) - 1.0;
}

fn ulong fnv1a64_u32(ulong h, uint v) {
    for (uint s = 0; s < 32; s += 8) {
        h ^= (ulong)((v >> s) & 0xFF);
        h *= 1099511628211;
    }
    return h;
}

fn ulong fnv1a64_f64(ulong h, double v) {
    long q = (long)(v * 1048576.0 + (v >= 0.0 ? 0.5 : -0.5));
    ulong u = (ulong)q;
    h = fnv1a64_u32(h, (uint)(u & 0xFFFFFFFF));
    h = fnv1a64_u32(h, (uint)(u >> 32));
    return h;
}
