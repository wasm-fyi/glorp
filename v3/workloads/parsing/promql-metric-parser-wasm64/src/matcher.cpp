#include "matcher.hpp"
#include <string.h>

extern "C" {
#include "re.h"
#include "xxhash.h"
}

namespace promql {

static void hash_span(XXH64_state_t *st, StrSpan sp) {
    XXH64_update(st, &sp.len, sizeof(sp.len));
    if (sp.len > 0 && sp.ptr) {
        XXH64_update(st, sp.ptr, sp.len);
    }
}

static void hash_expr_rec(XXH64_state_t *st, const Expr *e) {
    if (!e) {
        uint8_t zero = 0;
        XXH64_update(st, &zero, 1);
        return;
    }
    uint8_t k = static_cast<uint8_t>(e->kind);
    XXH64_update(st, &k, 1);
    switch (e->kind) {
        case ExprKind::NUMBER: {
            int64_t q = __builtin_wasm_trunc_saturate_s_i64_f64(e->number_val * 1000.0);
            XXH64_update(st, &q, sizeof(q));
            break;
        }
        case ExprKind::STRING:
            hash_span(st, e->str_val);
            break;
        case ExprKind::VECTOR_SELECTOR:
            hash_span(st, e->metric_name);
            XXH64_update(st, &e->matcher_count, sizeof(e->matcher_count));
            for (uint32_t i = 0; i < e->matcher_count; ++i) {
                uint8_t op = static_cast<uint8_t>(e->matchers[i].op);
                XXH64_update(st, &op, 1);
                hash_span(st, e->matchers[i].name);
                hash_span(st, e->matchers[i].value);
            }
            XXH64_update(st, &e->offset_ms, sizeof(e->offset_ms));
            XXH64_update(st, &e->at_ts_ms, sizeof(e->at_ts_ms));
            break;
        case ExprKind::MATRIX_SELECTOR:
        case ExprKind::SUBQUERY:
            XXH64_update(st, &e->range_ms, sizeof(e->range_ms));
            XXH64_update(st, &e->step_ms, sizeof(e->step_ms));
            XXH64_update(st, &e->offset_ms, sizeof(e->offset_ms));
            hash_expr_rec(st, e->sub_expr);
            break;
        case ExprKind::CALL:
            hash_span(st, e->func_name);
            XXH64_update(st, &e->arg_count, sizeof(e->arg_count));
            for (uint32_t i = 0; i < e->arg_count; ++i) hash_expr_rec(st, e->args[i]);
            break;
        case ExprKind::UNARY: {
            uint8_t neg = e->unary_neg ? 1 : 0;
            XXH64_update(st, &neg, 1);
            hash_expr_rec(st, e->sub_expr);
            break;
        }
        case ExprKind::BINARY: {
            uint8_t bop = static_cast<uint8_t>(e->bin_op);
            XXH64_update(st, &bop, 1);
            XXH64_update(st, &e->vmatch.match_label_count, sizeof(uint32_t));
            for (uint32_t i = 0; i < e->vmatch.match_label_count; ++i) {
                hash_span(st, e->vmatch.match_labels[i]);
            }
            hash_expr_rec(st, e->lhs);
            hash_expr_rec(st, e->rhs);
            break;
        }
        case ExprKind::AGGREGATION: {
            uint8_t aop = static_cast<uint8_t>(e->agg_op);
            uint8_t wo = e->agg_without ? 1 : 0;
            XXH64_update(st, &aop, 1);
            XXH64_update(st, &wo, 1);
            for (uint32_t i = 0; i < e->grouping_count; ++i) hash_span(st, e->grouping[i]);
            hash_expr_rec(st, e->agg_param);
            hash_expr_rec(st, e->agg_expr);
            break;
        }
        case ExprKind::PAREN:
            hash_expr_rec(st, e->sub_expr);
            break;
    }
}

uint64_t hash_ast(const Expr *e) {
    XXH64_state_t st;
    XXH64_reset(&st, 0x50726f6d514c32ULL);
    hash_expr_rec(&st, e);
    return XXH64_digest(&st);
}

static const char *lookup_label(const TimeSeries &ts, StrSpan key) {
    if (key.len == 8 && memcmp(key.ptr, "__name__", 8) == 0) {
        return ts.metric;
    }
    for (uint32_t i = 0; i < ts.label_count; ++i) {
        if (strlen(ts.labels[i].k) == key.len && memcmp(ts.labels[i].k, key.ptr, key.len) == 0) {
            return ts.labels[i].v;
        }
    }
    return "";
}

static bool match_selector_series(const Expr *sel, const TimeSeries &ts) {
    if (sel->metric_name.len > 0) {
        if (strlen(ts.metric) != sel->metric_name.len ||
            memcmp(ts.metric, sel->metric_name.ptr, sel->metric_name.len) != 0) {
            return false;
        }
    }
    for (uint32_t i = 0; i < sel->matcher_count; ++i) {
        const LabelMatcher &m = sel->matchers[i];
        const char *actual = lookup_label(ts, m.name);
        uint32_t alen = static_cast<uint32_t>(strlen(actual));
        if (m.op == MatchOp::EQ) {
            if (alen != m.value.len || memcmp(actual, m.value.ptr, m.value.len) != 0) return false;
        } else if (m.op == MatchOp::NEQ) {
            if (alen == m.value.len && memcmp(actual, m.value.ptr, m.value.len) == 0) return false;
        } else {
            // Regex match using tiny-regex-c (full-string anchor check via anchored pattern or matchlen)
            int mlen = 0;
            int idx = re_match(m.value.ptr, actual, &mlen);
            bool matched = (idx == 0 && static_cast<uint32_t>(mlen) == alen);
            if (m.op == MatchOp::RE && !matched) return false;
            if (m.op == MatchOp::NRE && matched) return false;
        }
    }
    return true;
}

uint32_t evaluate_selectors(const Expr *e, const TimeSeries *series, uint32_t series_count, uint64_t *out_acc) {
    if (!e) return 0;
    uint32_t hits = 0;
    if (e->kind == ExprKind::VECTOR_SELECTOR) {
        for (uint32_t i = 0; i < series_count; ++i) {
            if (match_selector_series(e, series[i])) {
                ++hits;
                *out_acc = (*out_acc * 1315423911ULL) ^ (i + 1) ^
                           static_cast<uint64_t>(__builtin_wasm_trunc_saturate_u_i64_f64(series[i].value * 100.0));
            }
        }
        return hits;
    }
    hits += evaluate_selectors(e->sub_expr, series, series_count, out_acc);
    hits += evaluate_selectors(e->lhs, series, series_count, out_acc);
    hits += evaluate_selectors(e->rhs, series, series_count, out_acc);
    hits += evaluate_selectors(e->agg_param, series, series_count, out_acc);
    hits += evaluate_selectors(e->agg_expr, series, series_count, out_acc);
    for (uint32_t i = 0; i < e->arg_count; ++i) {
        hits += evaluate_selectors(e->args[i], series, series_count, out_acc);
    }
    return hits;
}

} // namespace promql
