#pragma once

#include "mp_wrap.hpp"

struct PellSolution {
    MpInt x;
    MpInt y;
    uint32_t period;
    bool has_neg_pell;
};

uint64_t isqrt_u64(uint64_t n);
PellSolution solve_pell_continued_fraction(uint64_t D);
PellSolution solve_pell_chakravala(uint64_t D);
bool verify_pell_equation(uint64_t D, const MpInt& x, const MpInt& y, int64_t rhs);
