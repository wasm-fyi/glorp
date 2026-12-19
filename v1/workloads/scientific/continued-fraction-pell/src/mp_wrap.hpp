#pragma once

#include "glorp_shim.h"
#include "tommath.h"

struct MpInt {
    mp_int v;

    MpInt() { (void)mp_init(&v); }
    explicit MpInt(uint64_t x) {
        (void)mp_init(&v);
        mp_set_u64(&v, x);
    }
    explicit MpInt(int64_t x) {
        (void)mp_init(&v);
        mp_set_i64(&v, x);
    }
    MpInt(const MpInt& other) {
        (void)mp_init_copy(&v, &other.v);
    }
    MpInt(MpInt&& other) noexcept {
        v = other.v;
        other.v.dp = nullptr;
        other.v.used = 0;
        other.v.alloc = 0;
        other.v.sign = MP_ZPOS;
    }
    MpInt& operator=(const MpInt& other) {
        if (this != &other) {
            (void)mp_copy(&other.v, &v);
        }
        return *this;
    }
    MpInt& operator=(MpInt&& other) noexcept {
        if (this != &other) {
            mp_clear(&v);
            v = other.v;
            other.v.dp = nullptr;
            other.v.used = 0;
            other.v.alloc = 0;
            other.v.sign = MP_ZPOS;
        }
        return *this;
    }
    ~MpInt() {
        if (v.dp != nullptr) {
            mp_clear(&v);
        }
    }

    bool is_zero() const { return mp_iszero(&v); }
    bool is_neg() const { return mp_isneg(&v); }
    int cmp(const MpInt& o) const { return mp_cmp(&v, &o.v); }
    int cmp_u32(uint32_t d) const { return mp_cmp_d(&v, d); }
    uint64_t mag_u64() const { return mp_get_mag_u64(&v); }

    MpInt abs() const {
        MpInt r;
        (void)mp_abs(&v, &r.v);
        return r;
    }

    MpInt operator-() const {
        MpInt r;
        (void)mp_neg(&v, &r.v);
        return r;
    }

    MpInt operator+(const MpInt& o) const {
        MpInt r;
        (void)mp_add(&v, &o.v, &r.v);
        return r;
    }

    MpInt operator-(const MpInt& o) const {
        MpInt r;
        (void)mp_sub(&v, &o.v, &r.v);
        return r;
    }

    MpInt operator*(const MpInt& o) const {
        MpInt r;
        (void)mp_mul(&v, &o.v, &r.v);
        return r;
    }

    MpInt sqr() const {
        MpInt r;
        (void)mp_sqr(&v, &r.v);
        return r;
    }

    MpInt operator/(const MpInt& o) const {
        MpInt q;
        (void)mp_div(&v, &o.v, &q.v, nullptr);
        return q;
    }

    MpInt operator%(const MpInt& o) const {
        MpInt rem;
        (void)mp_mod(&v, &o.v, &rem.v);
        return rem;
    }

    uint64_t fnv_hash(uint64_t h) const {
        h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(v.used));
        h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(v.sign));
        for (int i = 0; i < v.used; ++i) {
            h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(v.dp[i]));
        }
        return h;
    }
};
