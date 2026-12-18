module mem;

// Standalone memcpy/memmove/memset + deterministic size-class slab pool allocator for CPython VM.

const usz RAW_HEAP_CAP = 3 * 1024 * 1024;
const usz NUM_SIZE_CLASSES = 9; // 16, 32, 64, 128, 256, 512, 1024, 2048, 4096 bytes

struct FreeBlock {
    FreeBlock* next;
}

char[RAW_HEAP_CAP] g_raw_heap;
usz g_raw_pos = 0;
FreeBlock*[NUM_SIZE_CLASSES] g_free_lists;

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

fn void* memset(void* dst, int val, usz n) @export("memset") {
    char* d = (char*)dst;
    char c = (char)val;
    for (usz i = 0; i < n; i++) {
        d[i] = c;
    }
    return dst;
}

fn void heap_reset() {
    g_raw_pos = 0;
    for (usz i = 0; i < NUM_SIZE_CLASSES; i++) {
        g_free_lists[i] = null;
    }
}

fn int size_to_class(usz size) {
    usz cap = 16;
    for (int cls = 0; cls < (int)NUM_SIZE_CLASSES; cls++) {
        if (size <= cap) return cls;
        cap <<= 1;
    }
    return -1;
}

fn usz class_to_size(int cls) {
    return (usz)16 << (uint)cls;
}

fn void* pool_alloc(usz size) {
    int cls = size_to_class(size);
    if (cls >= 0) {
        FreeBlock* fb = g_free_lists[cls];
        if (fb != null) {
            g_free_lists[cls] = fb.next;
            return (void*)fb;
        }
        size = class_to_size(cls);
    }
    usz aligned = (g_raw_pos + 7) & ~(usz)7;
    if (aligned + size > RAW_HEAP_CAP) return null;
    void* ptr = &g_raw_heap[aligned];
    g_raw_pos = aligned + size;
    return ptr;
}

fn void* pool_calloc(usz size) {
    void* p = pool_alloc(size);
    if (p != null) memset(p, 0, size);
    return p;
}

fn void pool_free(void* ptr, usz size) {
    if (ptr == null) return;
    int cls = size_to_class(size);
    if (cls >= 0) {
        FreeBlock* fb = (FreeBlock*)ptr;
        fb.next = g_free_lists[cls];
        g_free_lists[cls] = fb;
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

fn ulong fnv1a_bytes(char* data, usz len) {
    ulong h = 0xcbf29ce484222325;
    for (usz i = 0; i < len; i++) {
        h ^= (ulong)data[i];
        h *= 0x100000001b3;
    }
    return h;
}

fn bool bytes_eq(char* a, char* b, usz n) {
    for (usz i = 0; i < n; i++) {
        if (a[i] != b[i]) return false;
    }
    return true;
}
