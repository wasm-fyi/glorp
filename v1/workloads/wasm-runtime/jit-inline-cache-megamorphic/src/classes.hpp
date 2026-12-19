#pragma once
#include "vtable.hpp"

namespace ic {

void init_classes_lo(const VTable **table);
void init_classes_hi(const VTable **table);

template <uint32_t K>
struct ReceiverImpl {
    static constexpr uint32_t PRIME_A = 0x9E3779B1u + K * 0x1020307u;
    static constexpr uint64_t PRIME_B = 0xBF58476D1CE4E5B9ULL ^ (static_cast<uint64_t>(K) * 0x9E3779B97F4A7C15ULL);
    static constexpr uint32_t ROT = ((K * 5u + 3u) & 31u) | 1u;

    __attribute__((noinline))
    static uint64_t eval(const ObjHeader *raw, uint64_t arg) {
        const PolyObject *self = reinterpret_cast<const PolyObject *>(raw);
        uint64_t x = arg ^ self->hdr.acc ^ PRIME_B;
        if constexpr ((K & 3u) == 0u) {
            // Linear congruential + bit-rotate family
            x = x * (0x2545F4914F6CDD1DULL + K * 2ULL) + self->aux0;
            return (x << ROT) | (x >> (64u - ROT));
        } else if constexpr ((K & 3u) == 1u) {
            // Feistel-style two-round mix
            uint32_t lo = static_cast<uint32_t>(x) ^ self->hdr.state;
            uint32_t hi = static_cast<uint32_t>(x >> 32) + PRIME_A;
            lo ^= ((hi << ROT) | (hi >> (32u - ROT))) + self->coeff;
            hi ^= ((lo * PRIME_A) >> 7) ^ self->mask;
            return (static_cast<uint64_t>(hi) << 32) | lo;
        } else if constexpr ((K & 3u) == 2u) {
            // Galois LFSR step + aux fold
            uint64_t g = x ^ self->aux1;
            for (uint32_t r = 0; r < 3u; ++r) {
                uint64_t lsb = g & 1ULL;
                g >>= 1;
                if (lsb) g ^= (0xD800000000000000ULL | (K * 0x10101ULL));
            }
            return g + self->aux0;
        } else {
            // Horner polynomial step mod 2^64
            uint64_t c0 = self->aux0 ^ (K + 17ULL);
            uint64_t c1 = self->aux1 + PRIME_A;
            uint64_t c2 = PRIME_B ^ self->coeff;
            return ((x * c2 + c1) * x + c0) ^ (x >> 29);
        }
    }

    __attribute__((noinline))
    static void transform(ObjHeader *raw, uint32_t delta) {
        PolyObject *self = reinterpret_cast<PolyObject *>(raw);
        uint32_t d = delta ^ PRIME_A;
        if constexpr ((K & 1u) == 0u) {
            self->hdr.state = ((self->hdr.state << ROT) | (self->hdr.state >> (32u - ROT))) + d;
            self->hdr.acc ^= static_cast<uint64_t>(self->hdr.state) * (K + 3ULL);
        } else {
            self->hdr.state = (self->hdr.state ^ d) * (0x85EBCA6Bu + K * 2u);
            self->aux0 += static_cast<uint64_t>(self->hdr.state) ^ PRIME_B;
        }
    }

    __attribute__((noinline))
    static uint64_t combine(const ObjHeader *raw_a, const ObjHeader *raw_b) {
        const PolyObject *a = reinterpret_cast<const PolyObject *>(raw_a);
        uint64_t rhs = raw_b->vptr->eval(raw_b, a->hdr.acc ^ PRIME_B);
        return (a->aux0 ^ rhs) + static_cast<uint64_t>(K * 131u + a->hdr.state);
    }

    __attribute__((noinline))
    static uint32_t weight(const ObjHeader *raw) {
        const PolyObject *self = reinterpret_cast<const PolyObject *>(raw);
        return ((self->hdr.state ^ self->coeff) + (K * 37u + 11u)) & 0xFFFFu;
    }

    static const VTable vtable;
};

template <uint32_t K>
const VTable ReceiverImpl<K>::vtable = {
    K,
    K & 3u,
    &ReceiverImpl<K>::eval,
    &ReceiverImpl<K>::transform,
    &ReceiverImpl<K>::combine,
    &ReceiverImpl<K>::weight
};

} // namespace ic
