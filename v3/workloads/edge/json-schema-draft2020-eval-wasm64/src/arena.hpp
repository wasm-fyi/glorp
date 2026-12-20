#pragma once

#include <stddef.h>
#include <stdint.h>
#include <string.h>
#include "glorp_shim.h"

namespace js2020 {

struct StrView {
    const char *data = nullptr;
    uint32_t len = 0;

    constexpr StrView() = default;
    constexpr StrView(const char *d, uint32_t l) : data(d), len(l) {}

    static StrView from_cstr(const char *s) {
        if (!s) return {};
        return StrView(s, static_cast<uint32_t>(strlen(s)));
    }

    bool empty() const { return len == 0; }

    bool equals(const StrView &o) const {
        if (len != o.len) return false;
        if (len == 0) return true;
        return memcmp(data, o.data, len) == 0;
    }

    bool equals_cstr(const char *s) const {
        size_t sl = strlen(s);
        if (len != sl) return false;
        return len == 0 || memcmp(data, s, len) == 0;
    }

    int compare(const StrView &o) const {
        uint32_t m = len < o.len ? len : o.len;
        if (m > 0) {
            int c = memcmp(data, o.data, m);
            if (c != 0) return c;
        }
        if (len < o.len) return -1;
        if (len > o.len) return 1;
        return 0;
    }
};

class Arena {
public:
    void *alloc_bytes(size_t n, size_t align = 8) {
        if (n == 0) n = 1;
        size_t mask = align - 1;
        size_t padded = (n + mask) & ~mask;
        void *p = glorp_malloc(padded);
        if (p) memset(p, 0, padded);
        return p;
    }

    template <typename T>
    T *alloc(size_t count = 1) {
        return static_cast<T *>(alloc_bytes(sizeof(T) * count, alignof(T)));
    }

    StrView copy_str(const char *s, uint32_t len) {
        char *buf = static_cast<char *>(glorp_malloc(len + 1));
        if (len > 0) memcpy(buf, s, len);
        buf[len] = '\0';
        return StrView(buf, len);
    }

    StrView copy_cstr(const char *s) {
        if (!s) return StrView("", 0);
        return copy_str(s, static_cast<uint32_t>(strlen(s)));
    }
};

template <typename T>
struct Slice {
    T *data = nullptr;
    uint32_t len = 0;

    T &operator[](uint32_t i) { return data[i]; }
    const T &operator[](uint32_t i) const { return data[i]; }
    bool empty() const { return len == 0; }
};

template <typename T>
class Vec {
public:
    T *data_ = nullptr;
    uint32_t len_ = 0;
    uint32_t cap_ = 0;

    void reserve(uint32_t new_cap) {
        if (new_cap <= cap_) return;
        T *nd = static_cast<T *>(glorp_malloc(sizeof(T) * new_cap));
        if (len_ > 0 && data_) {
            memcpy(nd, data_, sizeof(T) * len_);
        }
        data_ = nd;
        cap_ = new_cap;
    }

    void push(const T &v) {
        if (len_ == cap_) {
            uint32_t nc = cap_ == 0 ? 8 : cap_ * 2;
            reserve(nc);
        }
        data_[len_++] = v;
    }

    void pop() {
        if (len_ > 0) len_--;
    }

    void clear() { len_ = 0; }
    uint32_t size() const { return len_; }
    bool empty() const { return len_ == 0; }
    T &operator[](uint32_t i) { return data_[i]; }
    const T &operator[](uint32_t i) const { return data_[i]; }
    T &back() { return data_[len_ - 1]; }
    const T &back() const { return data_[len_ - 1]; }

    Slice<T> freeze() const { return Slice<T>{data_, len_}; }
};

struct StrBuf {
    char *data = nullptr;
    uint32_t len = 0;
    uint32_t cap = 0;

    void ensure(uint32_t extra) {
        if (len + extra + 1 <= cap) return;
        uint32_t nc = cap == 0 ? 256 : cap * 2;
        while (nc < len + extra + 1) nc *= 2;
        char *nd = static_cast<char *>(glorp_malloc(nc));
        if (len > 0 && data) memcpy(nd, data, len);
        data = nd;
        cap = nc;
    }

    void append(const char *s, uint32_t n) {
        ensure(n);
        if (n > 0) memcpy(data + len, s, n);
        len += n;
        data[len] = '\0';
    }

    void append(const char *s) { append(s, static_cast<uint32_t>(strlen(s))); }
    void append(StrView sv) { append(sv.data, sv.len); }
    void push(char c) {
        ensure(1);
        data[len++] = c;
        data[len] = '\0';
    }

    void append_u64(uint64_t v) {
        char tmp[32];
        uint32_t n = 0;
        if (v == 0) {
            push('0');
            return;
        }
        while (v > 0) {
            tmp[n++] = static_cast<char>('0' + (v % 10));
            v /= 10;
        }
        ensure(n);
        for (uint32_t i = 0; i < n; ++i) {
            data[len++] = tmp[n - 1 - i];
        }
        data[len] = '\0';
    }

    void append_i64(int64_t v) {
        if (v < 0) {
            push('-');
            append_u64(static_cast<uint64_t>(-(v + 1)) + 1ULL);
        } else {
            append_u64(static_cast<uint64_t>(v));
        }
    }

    void clear() {
        len = 0;
        if (data) data[0] = '\0';
    }

    StrView view() const { return StrView(data ? data : "", len); }
};

} // namespace js2020
