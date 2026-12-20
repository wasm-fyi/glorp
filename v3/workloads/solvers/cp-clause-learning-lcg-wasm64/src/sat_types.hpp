#ifndef LCG_SAT_TYPES_HPP
#define LCG_SAT_TYPES_HPP

#include <stdint.h>
#include <stddef.h>

namespace lcg {

using Var = uint32_t;
using ClauseRef = uint32_t;

static constexpr Var VAR_UNDEF = 0xffffffffu;
static constexpr ClauseRef CLAUSE_UNDEF = 0xffffffffu;

struct Lit {
    uint32_t x;

    constexpr Lit() : x(0xffffffffu) {}
    explicit constexpr Lit(uint32_t raw) : x(raw) {}
    constexpr Lit(Var v, bool neg) : x((v << 1) | static_cast<uint32_t>(neg)) {}

    constexpr Var var() const { return x >> 1; }
    constexpr bool sign() const { return (x & 1u) != 0; }
    constexpr Lit operator~() const { return Lit(x ^ 1u); }
    constexpr bool valid() const { return x != 0xffffffffu; }
    constexpr bool operator==(Lit o) const { return x == o.x; }
    constexpr bool operator!=(Lit o) const { return x != o.x; }
};

static constexpr Lit LIT_UNDEF = Lit(0xffffffffu);
/* Var 0 is reserved as constant TRUE (assigned True at level 0). */
static constexpr Lit LIT_TRUE  = Lit(0u, false);
static constexpr Lit LIT_FALSE = Lit(0u, true);

enum class LBool : uint8_t {
    Undef = 0,
    True  = 1,
    False = 2
};

enum class ReasonKind : uint8_t {
    Decision = 0,
    Clause   = 1,
    Binary   = 2,
    LazyProp = 3
};

struct Reason {
    ReasonKind kind;
    uint16_t prop_id;
    uint8_t tag;
    uint32_t data0;
    int32_t data1;

    static constexpr Reason decision() {
        return Reason{ReasonKind::Decision, 0, 0, 0, 0};
    }
    static constexpr Reason clause(ClauseRef cr) {
        return Reason{ReasonKind::Clause, 0, 0, cr, 0};
    }
    static constexpr Reason binary(Lit other) {
        return Reason{ReasonKind::Binary, 0, 0, other.x, 0};
    }
    static constexpr Reason lazy(uint16_t pid, uint8_t t, uint32_t d0, int32_t d1) {
        return Reason{ReasonKind::LazyProp, pid, t, d0, d1};
    }
};

struct Watch {
    ClauseRef cr;
    Lit blocker;
    bool is_binary;
};

struct Clause {
    uint32_t size;
    uint32_t lbd;
    float activity;
    uint8_t learned;
    uint8_t deleted;
    uint16_t pad;
    uint32_t lits_offset; /* offset into solver's flat lit_pool_ */
};

enum class LitHookKind : uint8_t {
    None = 0,
    IntGe = 1,
    IntLe = 2,
    IntEq = 3,
    IntNe = 4
};

struct LitHook {
    uint16_t int_var;
    LitHookKind kind;
    int32_t val;
};

struct BoundUndo {
    uint16_t int_var;
    uint8_t is_lb;
    int32_t old_bound;
};

} // namespace lcg

#endif /* LCG_SAT_TYPES_HPP */
