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
        for (usz i = 0; i < n; i++) d[i] = s[i];
    } else if (d > s) {
        for (usz i = n; i > 0; i--) d[i - 1] = s[i - 1];
    }
    return dst;
}

fn void* memset(void* dst, int c, usz n) @export("memset") {
    char* d = (char*)dst;
    char v = (char)c;
    for (usz i = 0; i < n; i++) {
        d[i] = v;
    }
    return dst;
}

fn usz strlen(char* s) @export("strlen") {
    usz len = 0;
    while (s[len] != 0) {
        len++;
    }
    return len;
}
