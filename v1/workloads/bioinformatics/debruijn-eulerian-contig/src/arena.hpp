#ifndef DEBRUIJN_ARENA_HPP
#define DEBRUIJN_ARENA_HPP

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
#include "glorp_shim.h"

/* Freestanding placement new (no STL <new> dependency) */
inline void* operator new(size_t, void* ptr) noexcept { return ptr; }
inline void operator delete(void*, void*) noexcept {}

namespace dbg {

template <typename T>
inline void swap_val(T& a, T& b) noexcept {
    T tmp = static_cast<T&&>(a);
    a = static_cast<T&&>(b);
    b = static_cast<T&&>(tmp);
}

template <typename T>
inline T min_val(T a, T b) noexcept {
    return a < b ? a : b;
}

template <typename T>
inline T max_val(T a, T b) noexcept {
    return a > b ? a : b;
}

inline uint32_t abs_diff(uint32_t a, uint32_t b) noexcept {
    return a >= b ? (a - b) : (b - a);
}

inline uint32_t popcount4(uint8_t m) noexcept {
    static constexpr uint8_t LUT[16] = {
        0, 1, 1, 2, 1, 2, 2, 3,
        1, 2, 2, 3, 2, 3, 3, 4
    };
    return LUT[m & 0x0Fu];
}

inline uint8_t ctz4(uint8_t m) noexcept {
    if (m & 1u) return 0u;
    if (m & 2u) return 1u;
    if (m & 4u) return 2u;
    return 3u;
}

/* Deterministic SplitMix64 PRNG */
struct Rng {
    uint64_t state;

    explicit Rng(uint64_t seed) noexcept : state(seed) {}

    uint64_t next_u64() noexcept {
        return glorp_splitmix64(&state);
    }

    uint32_t next_u32() noexcept {
        return static_cast<uint32_t>(next_u64() >> 32);
    }

    uint32_t bounded(uint32_t bound) noexcept {
        if (bound <= 1u) return 0u;
        return static_cast<uint32_t>(next_u64() % bound);
    }
};

/* Freestanding dynamic vector backed by glorp_malloc/glorp_free.
 * Supports both POD and move-only non-trivial types without exceptions/RTTI. */
template <typename T>
class Vec {
public:
    Vec() noexcept : data_(nullptr), size_(0), cap_(0) {}

    ~Vec() noexcept {
        free_mem();
    }

    Vec(const Vec&) = delete;
    Vec& operator=(const Vec&) = delete;

    Vec(Vec&& other) noexcept
        : data_(other.data_), size_(other.size_), cap_(other.cap_) {
        other.data_ = nullptr;
        other.size_ = 0;
        other.cap_ = 0;
    }

    Vec& operator=(Vec&& other) noexcept {
        if (this != &other) {
            free_mem();
            data_ = other.data_;
            size_ = other.size_;
            cap_ = other.cap_;
            other.data_ = nullptr;
            other.size_ = 0;
            other.cap_ = 0;
        }
        return *this;
    }

    uint32_t size() const noexcept { return size_; }
    uint32_t capacity() const noexcept { return cap_; }
    bool empty() const noexcept { return size_ == 0; }

    T* data() noexcept { return data_; }
    const T* data() const noexcept { return data_; }

    T& operator[](uint32_t i) noexcept { return data_[i]; }
    const T& operator[](uint32_t i) const noexcept { return data_[i]; }

    T& back() noexcept { return data_[size_ - 1u]; }
    const T& back() const noexcept { return data_[size_ - 1u]; }

    T* begin() noexcept { return data_; }
    T* end() noexcept { return data_ + size_; }
    const T* begin() const noexcept { return data_; }
    const T* end() const noexcept { return data_ + size_; }

    void reserve(uint32_t new_cap) noexcept {
        if (new_cap <= cap_) return;
        T* mem = static_cast<T*>(glorp_malloc(static_cast<size_t>(new_cap) * sizeof(T)));
        if (!mem) __builtin_trap();
        for (uint32_t i = 0; i < size_; ++i) {
            ::new (static_cast<void*>(mem + i)) T(static_cast<T&&>(data_[i]));
            data_[i].~T();
        }
        if (data_) glorp_free(data_);
        data_ = mem;
        cap_ = new_cap;
    }

    void resize(uint32_t new_size) noexcept {
        if (new_size > cap_) {
            uint32_t grow = cap_ ? cap_ * 2u : 8u;
            if (grow < new_size) grow = new_size;
            reserve(grow);
        }
        if (new_size > size_) {
            for (uint32_t i = size_; i < new_size; ++i) {
                ::new (static_cast<void*>(data_ + i)) T();
            }
        } else {
            for (uint32_t i = new_size; i < size_; ++i) {
                data_[i].~T();
            }
        }
        size_ = new_size;
    }

    void resize(uint32_t new_size, const T& fill_val) noexcept {
        if (new_size > cap_) {
            uint32_t grow = cap_ ? cap_ * 2u : 8u;
            if (grow < new_size) grow = new_size;
            reserve(grow);
        }
        if (new_size > size_) {
            for (uint32_t i = size_; i < new_size; ++i) {
                ::new (static_cast<void*>(data_ + i)) T(fill_val);
            }
        } else {
            for (uint32_t i = new_size; i < size_; ++i) {
                data_[i].~T();
            }
        }
        size_ = new_size;
    }

    void push_back(const T& v) noexcept {
        if (size_ == cap_) {
            reserve(cap_ ? cap_ * 2u : 8u);
        }
        ::new (static_cast<void*>(data_ + size_)) T(v);
        ++size_;
    }

    void push_back(T&& v) noexcept {
        if (size_ == cap_) {
            reserve(cap_ ? cap_ * 2u : 8u);
        }
        ::new (static_cast<void*>(data_ + size_)) T(static_cast<T&&>(v));
        ++size_;
    }

    void pop_back() noexcept {
        if (size_ > 0u) {
            --size_;
            data_[size_].~T();
        }
    }

    void clear() noexcept {
        for (uint32_t i = 0; i < size_; ++i) {
            data_[i].~T();
        }
        size_ = 0;
    }

    void free_mem() noexcept {
        clear();
        if (data_) {
            glorp_free(data_);
            data_ = nullptr;
        }
        cap_ = 0;
    }

    bool contains(const T& val) const noexcept {
        for (uint32_t i = 0; i < size_; ++i) {
            if (data_[i] == val) return true;
        }
        return false;
    }

    bool remove_first(const T& val) noexcept {
        for (uint32_t i = 0; i < size_; ++i) {
            if (data_[i] == val) {
                for (uint32_t j = i + 1u; j < size_; ++j) {
                    data_[j - 1u] = static_cast<T&&>(data_[j]);
                }
                pop_back();
                return true;
            }
        }
        return false;
    }

private:
    T* data_;
    uint32_t size_;
    uint32_t cap_;
};

/* Deterministic iterative heapsort (O(n log n) worst-case, O(1) stack) */
template <typename T, typename Less>
void heapsort(T* arr, uint32_t n, Less less) noexcept {
    if (n < 2u) return;
    for (uint32_t start = n / 2u; start > 0u; --start) {
        uint32_t root = start - 1u;
        while (root * 2u + 1u < n) {
            uint32_t child = root * 2u + 1u;
            if (child + 1u < n && less(arr[child], arr[child + 1u])) {
                ++child;
            }
            if (less(arr[root], arr[child])) {
                swap_val(arr[root], arr[child]);
                root = child;
            } else {
                break;
            }
        }
    }
    for (uint32_t end = n - 1u; end > 0u; --end) {
        swap_val(arr[0], arr[end]);
        uint32_t root = 0u;
        while (root * 2u + 1u < end) {
            uint32_t child = root * 2u + 1u;
            if (child + 1u < end && less(arr[child], arr[child + 1u])) {
                ++child;
            }
            if (less(arr[root], arr[child])) {
                swap_val(arr[root], arr[child]);
                root = child;
            } else {
                break;
            }
        }
    }
}

} // namespace dbg

#endif // DEBRUIJN_ARENA_HPP
