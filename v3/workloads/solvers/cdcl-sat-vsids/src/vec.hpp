#pragma once
#include <stddef.h>
#include <stdint.h>
#include "glorp_shim.h"

inline void* operator new(size_t, void* p) noexcept { return p; }

namespace sat {

template <typename T>
class Vec {
public:
    Vec() : data_(nullptr), sz_(0), cap_(0) {}
    explicit Vec(uint32_t n) : data_(nullptr), sz_(0), cap_(0) { resize(n); }
    Vec(uint32_t n, const T& val) : data_(nullptr), sz_(0), cap_(0) { resize(n, val); }

    ~Vec() {
        destroy_all();
        if (data_) glorp_free(data_);
    }

    Vec(const Vec&) = delete;
    Vec& operator=(const Vec&) = delete;

    Vec(Vec&& o) noexcept : data_(o.data_), sz_(o.sz_), cap_(o.cap_) {
        o.data_ = nullptr;
        o.sz_ = 0;
        o.cap_ = 0;
    }

    Vec& operator=(Vec&& o) noexcept {
        if (this != &o) {
            destroy_all();
            if (data_) glorp_free(data_);
            data_ = o.data_;
            sz_ = o.sz_;
            cap_ = o.cap_;
            o.data_ = nullptr;
            o.sz_ = 0;
            o.cap_ = 0;
        }
        return *this;
    }

    void reserve(uint32_t min_cap) {
        if (min_cap <= cap_) return;
        uint32_t ncap = cap_ ? cap_ : 8u;
        while (ncap < min_cap) {
            uint32_t grow = (ncap >> 1) + 4u;
            ncap += grow;
        }
        T* nd = static_cast<T*>(glorp_malloc(static_cast<size_t>(ncap) * sizeof(T)));
        if (data_) {
            for (uint32_t i = 0; i < sz_; ++i) {
                new (&nd[i]) T(static_cast<T&&>(data_[i]));
                data_[i].~T();
            }
            glorp_free(data_);
        }
        data_ = nd;
        cap_ = ncap;
    }

    void resize(uint32_t n) {
        if (n > cap_) reserve(n);
        if (n > sz_) {
            for (uint32_t i = sz_; i < n; ++i) new (&data_[i]) T();
        } else {
            for (uint32_t i = n; i < sz_; ++i) data_[i].~T();
        }
        sz_ = n;
    }

    void resize(uint32_t n, const T& val) {
        if (n > cap_) reserve(n);
        if (n > sz_) {
            for (uint32_t i = sz_; i < n; ++i) new (&data_[i]) T(val);
        } else {
            for (uint32_t i = n; i < sz_; ++i) data_[i].~T();
        }
        sz_ = n;
    }

    void push(const T& v) {
        if (sz_ == cap_) reserve(sz_ + 1u);
        new (&data_[sz_++]) T(v);
    }

    void push(T&& v) {
        if (sz_ == cap_) reserve(sz_ + 1u);
        new (&data_[sz_++]) T(static_cast<T&&>(v));
    }

    void pop() {
        --sz_;
        data_[sz_].~T();
    }

    void shrink(uint32_t n) {
        uint32_t nsz = sz_ - n;
        for (uint32_t i = nsz; i < sz_; ++i) data_[i].~T();
        sz_ = nsz;
    }

    void clear() {
        destroy_all();
        sz_ = 0;
    }

    void copy_to(Vec<T>& dst) const {
        dst.clear();
        dst.reserve(sz_);
        for (uint32_t i = 0; i < sz_; ++i) new (&dst.data_[i]) T(data_[i]);
        dst.sz_ = sz_;
    }

    T& operator[](uint32_t i) { return data_[i]; }
    const T& operator[](uint32_t i) const { return data_[i]; }
    T& back() { return data_[sz_ - 1u]; }
    const T& back() const { return data_[sz_ - 1u]; }
    T* data() { return data_; }
    const T* data() const { return data_; }
    uint32_t size() const { return sz_; }
    uint32_t capacity() const { return cap_; }
    bool empty() const { return sz_ == 0u; }

private:
    void destroy_all() {
        for (uint32_t i = 0; i < sz_; ++i) data_[i].~T();
    }

    T* data_;
    uint32_t sz_;
    uint32_t cap_;
};

} // namespace sat
