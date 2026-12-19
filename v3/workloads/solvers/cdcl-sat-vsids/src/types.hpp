#pragma once
#include <stdint.h>

namespace sat {

using Var = int32_t;
using CRef = uint32_t;

inline constexpr Var kVarUndef = -1;
inline constexpr CRef kCRefUndef = 0xFFFFFFFFu;

struct Lit {
    int32_t x;

    constexpr Lit() : x(-1) {}
    constexpr explicit Lit(int32_t raw) : x(raw) {}

    static constexpr Lit make(Var v, bool sign) {
        return Lit((v << 1) | (sign ? 1 : 0));
    }

    constexpr Var var() const { return x >> 1; }
    constexpr bool sign() const { return (x & 1) != 0; }
    constexpr int32_t idx() const { return x; }
    constexpr Lit operator~() const { return Lit(x ^ 1); }
    constexpr bool operator==(Lit o) const { return x == o.x; }
    constexpr bool operator!=(Lit o) const { return x != o.x; }
    constexpr bool operator<(Lit o) const { return x < o.x; }
};

inline constexpr Lit kLitUndef(-2);
inline constexpr Lit kLitError(-1);

enum class LBool : uint8_t {
    True = 0,
    False = 1,
    Undef = 2
};

constexpr LBool lbool_xor(LBool a, bool flip) {
    return (a == LBool::Undef) ? LBool::Undef : static_cast<LBool>(static_cast<uint8_t>(a) ^ (flip ? 1u : 0u));
}

struct Watcher {
    CRef cref;
    Lit blocker;
    Watcher() : cref(kCRefUndef), blocker(kLitUndef) {}
    Watcher(CRef cr, Lit bl) : cref(cr), blocker(bl) {}
};

enum class Status : uint8_t {
    Sat = 1,
    Unsat = 2,
    Unknown = 0
};

struct SolverStats {
    uint64_t decisions = 0;
    uint64_t propagations = 0;
    uint64_t conflicts = 0;
    uint64_t restarts = 0;
    uint64_t learned_clauses = 0;
    uint64_t glue_clauses = 0;
    uint64_t minimized_lits = 0;
    uint64_t db_reductions = 0;
    uint64_t arena_gcs = 0;
    uint64_t lbd_sum = 0;
    uint64_t binary_props = 0;
};

} // namespace sat
