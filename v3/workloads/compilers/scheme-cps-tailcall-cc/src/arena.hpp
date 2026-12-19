#pragma once

#include <stddef.h>
#include <stdint.h>
#include <string.h>
#include "glorp_shim.h"
#include "xxhash.h"

namespace scm {

template <typename T>
inline T *alloc_obj() {
    T *p = static_cast<T *>(glorp_calloc(1, sizeof(T)));
    if (!p) __builtin_trap();
    return p;
}

template <typename T>
inline T *alloc_arr(size_t n) {
    if (n == 0) return nullptr;
    T *p = static_cast<T *>(glorp_calloc(n, sizeof(T)));
    if (!p) __builtin_trap();
    return p;
}

template <typename T>
struct Vec {
    T *data = nullptr;
    uint32_t len = 0;
    uint32_t cap = 0;

    void clear() { len = 0; }
    bool empty() const { return len == 0; }
    uint32_t size() const { return len; }

    void reserve(uint32_t need) {
        if (need <= cap) return;
        uint32_t ncap = cap ? cap * 2 : 8;
        while (ncap < need) ncap *= 2;
        T *nd = static_cast<T *>(glorp_realloc(data, static_cast<size_t>(ncap) * sizeof(T)));
        if (!nd) __builtin_trap();
        data = nd;
        cap = ncap;
    }

    void push(const T &v) {
        reserve(len + 1);
        data[len++] = v;
    }

    void append(const T *src, uint32_t n) {
        if (n == 0) return;
        reserve(len + n);
        memcpy(data + len, src, static_cast<size_t>(n) * sizeof(T));
        len += n;
    }

    T &operator[](uint32_t i) { return data[i]; }
    const T &operator[](uint32_t i) const { return data[i]; }
    T &back() { return data[len - 1]; }
    const T &back() const { return data[len - 1]; }
    T *begin() { return data; }
    T *end() { return data + len; }
    const T *begin() const { return data; }
    const T *end() const { return data + len; }

    Vec<T> clone() const {
        Vec<T> out;
        if (len > 0) {
            out.reserve(len);
            memcpy(out.data, data, static_cast<size_t>(len) * sizeof(T));
            out.len = len;
        }
        return out;
    }
};

using SymId = uint32_t;
static constexpr SymId INVALID_SYM = 0xffffffffu;

struct StrSlice {
    const char *ptr = nullptr;
    uint32_t len = 0;

    bool equals(const char *s) const {
        size_t sl = strlen(s);
        return sl == len && (len == 0 || memcmp(ptr, s, len) == 0);
    }
    bool equals(const StrSlice &o) const {
        return len == o.len && (len == 0 || memcmp(ptr, o.ptr, len) == 0);
    }
};

/// XXH64-backed symbol interner (reset cleanly on every benchmark invocation).
struct SymTable {
    struct Entry {
        char *text;
        uint32_t len;
        uint64_t hash;
    };

    Vec<Entry> syms;
    Vec<uint32_t> buckets; // open-addressed hash table, 0 = empty, else id+1
    uint32_t gensym_counter = 0;

    void init() {
        syms.clear();
        buckets.clear();
        buckets.reserve(256);
        buckets.len = 256;
        memset(buckets.data, 0, 256 * sizeof(uint32_t));
        gensym_counter = 0;
    }

    void rehash() {
        uint32_t ncap = buckets.len * 2;
        uint32_t *nb = alloc_arr<uint32_t>(ncap);
        uint32_t mask = ncap - 1;
        for (uint32_t id = 0; id < syms.len; id++) {
            uint32_t slot = static_cast<uint32_t>(syms[id].hash) & mask;
            while (nb[slot] != 0) slot = (slot + 1) & mask;
            nb[slot] = id + 1;
        }
        buckets.data = nb;
        buckets.len = ncap;
        buckets.cap = ncap;
    }

    SymId intern(const char *s, uint32_t len) {
        if ((syms.len + 1) * 2 >= buckets.len) rehash();
        uint64_t h = XXH64(s, len, 0x5c3e1234ULL);
        uint32_t mask = buckets.len - 1;
        uint32_t slot = static_cast<uint32_t>(h) & mask;
        while (buckets[slot] != 0) {
            uint32_t id = buckets[slot] - 1;
            if (syms[id].hash == h && syms[id].len == len &&
                (len == 0 || memcmp(syms[id].text, s, len) == 0)) {
                return id;
            }
            slot = (slot + 1) & mask;
        }
        char *copy = static_cast<char *>(glorp_malloc(len + 1));
        if (!copy) __builtin_trap();
        if (len > 0) memcpy(copy, s, len);
        copy[len] = '\0';
        SymId id = syms.len;
        syms.push(Entry{copy, len, h});
        buckets[slot] = id + 1;
        return id;
    }

    SymId intern_cstr(const char *s) {
        return intern(s, static_cast<uint32_t>(strlen(s)));
    }

    SymId gensym(const char *prefix) {
        char buf[48];
        uint32_t plen = static_cast<uint32_t>(strlen(prefix));
        if (plen > 30) plen = 30;
        memcpy(buf, prefix, plen);
        buf[plen++] = '$';
        uint32_t n = gensym_counter++;
        char digits[16];
        uint32_t dlen = 0;
        if (n == 0) {
            digits[dlen++] = '0';
        } else {
            while (n > 0) {
                digits[dlen++] = static_cast<char>('0' + (n % 10));
                n /= 10;
            }
        }
        for (uint32_t i = 0; i < dlen; i++) {
            buf[plen++] = digits[dlen - 1 - i];
        }
        return intern(buf, plen);
    }

    const char *name(SymId id) const {
        return syms[id].text;
    }
};

} // namespace scm
