#pragma once

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
#include <string.h>
#include "glorp_shim.h"

inline void *operator new(size_t, void *p) noexcept { return p; }

namespace ssa {

template <typename T>
struct Vec {
    T *data_ = nullptr;
    uint32_t len_ = 0;
    uint32_t cap_ = 0;

    Vec() = default;
    ~Vec() {
        clear();
        if (data_) glorp_free(data_);
    }

    Vec(const Vec &o) {
        if (o.len_ > 0) {
            reserve(o.len_);
            for (uint32_t i = 0; i < o.len_; i++) new (&data_[i]) T(o.data_[i]);
            len_ = o.len_;
        }
    }

    Vec &operator=(const Vec &o) {
        if (this == &o) return *this;
        clear();
        if (o.len_ > 0) {
            reserve(o.len_);
            for (uint32_t i = 0; i < o.len_; i++) new (&data_[i]) T(o.data_[i]);
            len_ = o.len_;
        }
        return *this;
    }

    Vec(Vec &&o) noexcept : data_(o.data_), len_(o.len_), cap_(o.cap_) {
        o.data_ = nullptr;
        o.len_ = 0;
        o.cap_ = 0;
    }

    Vec &operator=(Vec &&o) noexcept {
        if (this == &o) return *this;
        clear();
        if (data_) glorp_free(data_);
        data_ = o.data_;
        len_ = o.len_;
        cap_ = o.cap_;
        o.data_ = nullptr;
        o.len_ = 0;
        o.cap_ = 0;
        return *this;
    }

    void reserve(uint32_t ncap) {
        if (ncap <= cap_) return;
        uint32_t c = cap_ ? cap_ * 2 : 8;
        while (c < ncap) c *= 2;
        T *nd = static_cast<T *>(glorp_malloc(static_cast<size_t>(c) * sizeof(T)));
        for (uint32_t i = 0; i < len_; i++) {
            new (&nd[i]) T(static_cast<T &&>(data_[i]));
            data_[i].~T();
        }
        if (data_) glorp_free(data_);
        data_ = nd;
        cap_ = c;
    }

    void resize(uint32_t nlen) {
        if (nlen > cap_) reserve(nlen);
        for (uint32_t i = len_; i < nlen; i++) new (&data_[i]) T();
        for (uint32_t i = nlen; i < len_; i++) data_[i].~T();
        len_ = nlen;
    }

    void assign(uint32_t nlen, const T &val) {
        clear();
        reserve(nlen);
        for (uint32_t i = 0; i < nlen; i++) new (&data_[i]) T(val);
        len_ = nlen;
    }

    void push(const T &v) {
        if (len_ == cap_) reserve(cap_ ? cap_ * 2 : 8);
        new (&data_[len_++]) T(v);
    }

    void push(T &&v) {
        if (len_ == cap_) reserve(cap_ ? cap_ * 2 : 8);
        new (&data_[len_++]) T(static_cast<T &&>(v));
    }

    T pop() {
        T v = static_cast<T &&>(data_[len_ - 1]);
        data_[len_ - 1].~T();
        len_--;
        return v;
    }

    void clear() {
        for (uint32_t i = 0; i < len_; i++) data_[i].~T();
        len_ = 0;
    }

    bool contains(const T &v) const {
        for (uint32_t i = 0; i < len_; i++) if (data_[i] == v) return true;
        return false;
    }

    void push_unique(const T &v) {
        if (!contains(v)) push(v);
    }

    uint32_t size() const { return len_; }
    bool empty() const { return len_ == 0; }
    T &operator[](uint32_t i) { return data_[i]; }
    const T &operator[](uint32_t i) const { return data_[i]; }
    T &back() { return data_[len_ - 1]; }
    const T &back() const { return data_[len_ - 1]; }
    T *begin() { return data_; }
    T *end() { return data_ + len_; }
    const T *begin() const { return data_; }
    const T *end() const { return data_ + len_; }
};

struct BitSet {
    Vec<uint64_t> words;
    uint32_t nbits = 0;

    void init(uint32_t n) {
        nbits = n;
        words.assign((n + 63u) >> 6, 0ULL);
    }
    void clear() {
        for (uint32_t i = 0; i < words.size(); i++) words[i] = 0ULL;
    }
    bool test(uint32_t b) const {
        return (words[b >> 6] & (1ULL << (b & 63u))) != 0;
    }
    void set(uint32_t b) {
        words[b >> 6] |= (1ULL << (b & 63u));
    }
    void reset(uint32_t b) {
        words[b >> 6] &= ~(1ULL << (b & 63u));
    }
    bool union_with(const BitSet &o) {
        bool changed = false;
        for (uint32_t i = 0; i < words.size(); i++) {
            uint64_t nw = words[i] | o.words[i];
            if (nw != words[i]) { words[i] = nw; changed = true; }
        }
        return changed;
    }
    bool operator==(const BitSet &o) const {
        if (words.size() != o.words.size()) return false;
        for (uint32_t i = 0; i < words.size(); i++) if (words[i] != o.words[i]) return false;
        return true;
    }
};

} // namespace ssa
