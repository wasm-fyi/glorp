#pragma once

#include "ast.hpp"
#include <stdint.h>

namespace promql {

struct LabelKV {
    const char *k;
    const char *v;
};

struct TimeSeries {
    const char *metric;
    const LabelKV *labels;
    uint32_t label_count;
    double value;
};

uint64_t hash_ast(const Expr *e);
uint32_t evaluate_selectors(const Expr *e, const TimeSeries *series, uint32_t series_count, uint64_t *out_acc);

} // namespace promql
