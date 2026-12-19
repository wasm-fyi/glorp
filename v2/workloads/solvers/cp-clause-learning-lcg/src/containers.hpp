#ifndef LCG_CONTAINERS_HPP
#define LCG_CONTAINERS_HPP

#include "glorp_shim.h"
#include <stddef.h>
#include <stdint.h>
#include <string.h>

inline void *operator new(size_t, void *p) noexcept { return p; }

namespace lcg {

template <typename T>
inline T min_val(T a, T b) { return a < b ? a : b; }

template <typename T>
inline T max_val(T a, T b) { return a > b ? a : b; }

template <typename T>
inline void swap_val(T &a, T &b) {
    T tmp = static_cast<T &&>(a);
    a = static_cast<T &&>(b);
    b = static_cast<T &&>(tmp);
}

/* Lightweight freestanding dynamic array backed by glorp_malloc/glorp_free. */
template <typename T>
class Vec {
public:
    Vec() : data_(nullptr), size_(0), cap_(0) {}

    ~Vec() {
        clear();
        if (data_) glorp_free(data_);
    }

    Vec(const Vec &other) : data_(nullptr), size_(0), cap_(0) {
        if (other.size_ > 0) {
            reserve(other.size_);
            for (uint32_t i = 0; i < other.size_; i++) {
                new (&data_[i]) T(other.data_[i]);
            }
            size_ = other.size_;
        }
    }

    Vec &operator=(const Vec &other) {
        if (this == &other) return *this;
        clear();
        reserve(other.size_);
        for (uint32_t i = 0; i < other.size_; i++) {
            new (&data_[i]) T(other.data_[i]);
        }
        size_ = other.size_;
        return *this;
    }

    Vec(Vec &&other) noexcept : data_(other.data_), size_(other.size_), cap_(other.cap_) {
        other.data_ = nullptr;
        other.size_ = 0;
        other.cap_ = 0;
    }

    Vec &operator=(Vec &&other) noexcept {
        if (this == &other) return *this;
        clear();
        if (data_) glorp_free(data_);
        data_ = other.data_;
        size_ = other.size_;
        cap_ = other.cap_;
        other.data_ = nullptr;
        other.size_ = 0;
        other.cap_ = 0;
        return *this;
    }

    void reserve(uint32_t new_cap) {
        if (new_cap <= cap_) return;
        uint32_t next_cap = cap_ ? cap_ : 8u;
        while (next_cap < new_cap) next_cap *= 2u;
        T *nd = static_cast<T *>(glorp_malloc(static_cast<size_t>(next_cap) * sizeof(T)));
        for (uint32_t i = 0; i < size_; i++) {
            new (&nd[i]) T(static_cast<T &&>(data_[i]));
            data_[i].~T();
        }
        if (data_) glorp_free(data_);
        data_ = nd;
        cap_ = next_cap;
    }

    void resize(uint32_t new_size, const T &val = T()) {
        if (new_size > cap_) reserve(new_size);
        for (uint32_t i = size_; i < new_size; i++) {
            new (&data_[i]) T(val);
        }
        for (uint32_t i = new_size; i < size_; i++) {
            data_[i].~T();
        }
        size_ = new_size;
    }

    void push(const T &v) {
        if (size_ == cap_) reserve(cap_ ? cap_ * 2u : 8u);
        new (&data_[size_++]) T(v);
    }

    void push(T &&v) {
        if (size_ == cap_) reserve(cap_ ? cap_ * 2u : 8u);
        new (&data_[size_++]) T(static_cast<T &&>(v));
    }

    void pop() {
        if (size_ > 0) {
            data_[--size_].~T();
        }
    }

    void shrink(uint32_t new_size) {
        while (size_ > new_size) {
            data_[--size_].~T();
        }
    }

    void clear() { shrink(0); }

    uint32_t size() const { return size_; }
    bool empty() const { return size_ == 0; }
    T *data() { return data_; }
    const T *data() const { return data_; }
    T &back() { return data_[size_ - 1]; }
    const T &back() const { return data_[size_ - 1]; }
    T &operator[](uint32_t i) { return data_[i]; }
    const T &operator[](uint32_t i) const { return data_[i]; }

private:
    T *data_;
    uint32_t size_;
    uint32_t cap_;
};

} // namespace lcg

#endif /* LCG_CONTAINERS_HPP */
