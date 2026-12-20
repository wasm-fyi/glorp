module mem;

fn void* memcpy(void* dst, void* src, usz n) @export("memcpy") {
    char* d = (char*)dst;
    char* s = (char*)src;
    for (usz i = 0; i < n; i++) {
        d[i] = s[i];
    }
    return dst;
}

fn void* memmove(void* dst, void* src, usz n) @export("memmove") {
    char* d = (char*)dst;
    char* s = (char*)src;
    if (d < s) {
        for (usz i = 0; i < n; i++) {
            d[i] = s[i];
        }
    } else if (d > s) {
        for (usz i = n; i > 0; i--) {
            d[i - 1] = s[i - 1];
        }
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

fn bool bytes_equal(char* a, char* b, usz n) {
    for (usz i = 0; i < n; i++) {
        if (a[i] != b[i]) return false;
    }
    return true;
}

fn ulong fnv1a_bytes(ulong h, char* data, usz len) {
    for (usz i = 0; i < len; i++) {
        h ^= (ulong)(char)data[i];
        h *= 0x100000001b3;
    }
    return h;
}

fn ulong fnv1a_u64(ulong h, ulong v) {
    h ^= v;
    h *= 0x100000001b3;
    h ^= h >> 33;
    h *= 0xff51afd7ed558ccd;
    h ^= h >> 33;
    return h;
}
