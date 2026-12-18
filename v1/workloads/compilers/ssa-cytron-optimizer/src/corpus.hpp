#pragma once

#include "ir.hpp"

namespace ssa {

struct TestCase {
    Function fn;
    int64_t inputs[3][4];
    uint32_t nparams = 0;
};

/* Generates 12 diverse 3-address CFG functions with multiple test input vectors each */
Vec<TestCase> build_ssa_corpus();

} // namespace ssa
