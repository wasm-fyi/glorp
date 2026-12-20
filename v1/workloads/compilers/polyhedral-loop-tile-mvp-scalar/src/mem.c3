module mem;

fn long abs64(long x) {
    return x < 0 ? -x : x;
}

fn long gcd64(long a, long b) {
    a = abs64(a);
    b = abs64(b);
    while (b != 0) {
        long t = a % b;
        a = b;
        b = t;
    }
    return a == 0 ? 1 : a;
}

// Exact integer floor division (for b > 0)
fn long floor_div(long a, long b) {
    if (b < 0) {
        a = -a;
        b = -b;
    }
    long q = a / b;
    long r = a % b;
    if (r != 0 && ((r < 0) != (b < 0))) {
        q -= 1;
    }
    return q;
}

// Exact integer ceiling division (for b > 0)
fn long ceil_div(long a, long b) {
    if (b < 0) {
        a = -a;
        b = -b;
    }
    long q = a / b;
    long r = a % b;
    if (r != 0 && ((r > 0) == (b > 0))) {
        q += 1;
    }
    return q;
}

fn void mem_zero(char* dst, usz len) {
    for (usz i = 0; i < len; i++) {
        dst[i] = 0;
    }
}

fn void mem_copy(char* dst, char* src, usz len) {
    for (usz i = 0; i < len; i++) {
        dst[i] = src[i];
    }
}

fn ulong mix64(ulong h, ulong x) {
    h ^= x;
    h *= 0x100000001b3;
    h ^= h >> 33;
    h *= 0xff51afd7ed558ccd;
    h ^= h >> 33;
    return h;
}
