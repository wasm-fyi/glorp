module mem;

fn void* memcpy(void* dst, void* src, usz n) @export("memcpy") {
    char* d = (char*)dst;
    char* s = (char*)src;
    for (usz i = 0; i < n; i++) {
        $$volatile_store(d + i, $$volatile_load(s + i));
    }
    return dst;
}

fn void* memset(void* dst, int val, usz n) @export("memset") {
    char* d = (char*)dst;
    char c = (char)val;
    for (usz i = 0; i < n; i++) {
        $$volatile_store(d + i, c);
    }
    return dst;
}
