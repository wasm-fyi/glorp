module mem;

fn void* memcpy(void* dst, void* src, usz n) @export("memcpy") {
    char* d = (char*)dst;
    char* s = (char*)src;
    for (usz i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

fn void* memmove(void* dst, void* src, usz n) @export("memmove") {
    char* d = (char*)dst;
    char* s = (char*)src;
    if (d < s) {
        for (usz i = 0; i < n; i++) d[i] = s[i];
    } else if (d > s) {
        for (usz i = n; i > 0; i--) d[i - 1] = s[i - 1];
    }
    return dst;
}

fn void* memset(void* dst, int val, usz n) @export("memset") {
    char* d = (char*)dst;
    char c = (char)val;
    for (usz i = 0; i < n; i++) d[i] = c;
    return dst;
}

fn ulong fnv1a_u64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211;
    return h;
}
