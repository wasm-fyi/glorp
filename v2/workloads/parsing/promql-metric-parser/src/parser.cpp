#include "parser.hpp"
#include <string.h>

namespace promql {

Parser::Parser(const char *src, uint32_t len, AstArena *arena)
    : lex_(src, len, arena), arena_(arena) {
    advance();
}

bool Parser::match(TokKind k) {
    if (cur_.kind == k) {
        advance();
        return true;
    }
    return false;
}

bool Parser::expect(TokKind k) {
    if (cur_.kind == k) {
        advance();
        return true;
    }
    has_err_ = true;
    return false;
}

static bool span_eq_ci(StrSpan s, const char *lit) {
    uint32_t n = static_cast<uint32_t>(strlen(lit));
    if (s.len != n) return false;
    for (uint32_t i = 0; i < n; ++i) {
        char c = s.ptr[i];
        if (c >= 'A' && c <= 'Z') c = static_cast<char>(c + 32);
        if (c != lit[i]) return false;
    }
    return true;
}

static bool try_agg_op(StrSpan s, AggOp *out) {
    if (span_eq_ci(s, "sum")) { *out = AggOp::SUM; return true; }
    if (span_eq_ci(s, "min")) { *out = AggOp::MIN; return true; }
    if (span_eq_ci(s, "max")) { *out = AggOp::MAX; return true; }
    if (span_eq_ci(s, "avg")) { *out = AggOp::AVG; return true; }
    if (span_eq_ci(s, "group")) { *out = AggOp::GROUP; return true; }
    if (span_eq_ci(s, "stddev")) { *out = AggOp::STDDEV; return true; }
    if (span_eq_ci(s, "stdvar")) { *out = AggOp::STDVAR; return true; }
    if (span_eq_ci(s, "count")) { *out = AggOp::COUNT; return true; }
    if (span_eq_ci(s, "count_values")) { *out = AggOp::COUNT_VALUES; return true; }
    if (span_eq_ci(s, "bottomk")) { *out = AggOp::BOTTOMK; return true; }
    if (span_eq_ci(s, "topk")) { *out = AggOp::TOPK; return true; }
    if (span_eq_ci(s, "quantile")) { *out = AggOp::QUANTILE; return true; }
    if (span_eq_ci(s, "limitk")) { *out = AggOp::LIMITK; return true; }
    if (span_eq_ci(s, "limit_ratio")) { *out = AggOp::LIMIT_RATIO; return true; }
    return false;
}

static int binop_prec(TokKind k, BinOp *op, bool *right_assoc, bool *is_cmp) {
    *right_assoc = false;
    *is_cmp = false;
    switch (k) {
        case TokKind::KW_OR:     *op = BinOp::OR; return 1;
        case TokKind::KW_AND:    *op = BinOp::AND; return 2;
        case TokKind::KW_UNLESS: *op = BinOp::UNLESS; return 2;
        case TokKind::EQL:       *op = BinOp::EQ; *is_cmp = true; return 3;
        case TokKind::NEQ:       *op = BinOp::NEQ; *is_cmp = true; return 3;
        case TokKind::LTE:       *op = BinOp::LTE; *is_cmp = true; return 3;
        case TokKind::LT:        *op = BinOp::LT; *is_cmp = true; return 3;
        case TokKind::GTE:       *op = BinOp::GTE; *is_cmp = true; return 3;
        case TokKind::GT:        *op = BinOp::GT; *is_cmp = true; return 3;
        case TokKind::ADD:       *op = BinOp::ADD; return 4;
        case TokKind::SUB:       *op = BinOp::SUB; return 4;
        case TokKind::MUL:       *op = BinOp::MUL; return 5;
        case TokKind::DIV:       *op = BinOp::DIV; return 5;
        case TokKind::MOD:       *op = BinOp::MOD; return 5;
        case TokKind::KW_ATAN2:  *op = BinOp::ATAN2; return 5;
        case TokKind::POW:       *op = BinOp::POW; *right_assoc = true; return 6;
        default: return -1;
    }
}

Expr *Parser::parse() {
    Expr *e = parse_expr(0);
    if (cur_.kind != TokKind::EOF_TOK) {
        has_err_ = true;
    }
    return e;
}

StrSpan *Parser::parse_label_list(uint32_t *out_count) {
    expect(TokKind::LPAREN);
    StrSpan tmp[32];
    uint32_t n = 0;
    while (cur_.kind != TokKind::RPAREN && cur_.kind != TokKind::EOF_TOK) {
        if (cur_.kind == TokKind::IDENT || cur_.kind == TokKind::METRIC_IDENT) {
            if (n < 32) tmp[n++] = cur_.text;
            advance();
        } else {
            has_err_ = true;
            break;
        }
        if (!match(TokKind::COMMA)) break;
    }
    expect(TokKind::RPAREN);
    *out_count = n;
    StrSpan *arr = arena_->alloc_array<StrSpan>(n);
    for (uint32_t i = 0; i < n; ++i) arr[i] = tmp[i];
    return arr;
}

void Parser::parse_modifiers(Expr *target) {
    for (int iter = 0; iter < 2; ++iter) {
        if (cur_.kind == TokKind::KW_OFFSET) {
            advance();
            bool neg = match(TokKind::SUB);
            if (cur_.kind == TokKind::DURATION) {
                target->offset_ms = neg ? -cur_.duration_ms : cur_.duration_ms;
                advance();
            } else {
                has_err_ = true;
            }
        } else if (cur_.kind == TokKind::AT) {
            advance();
            if (cur_.kind == TokKind::NUMBER) {
                // Use saturating float-to-int conversion (wasm2 nontrapping-fptoint)
                double ms = cur_.num_val * 1000.0;
                target->at_mod = AtModifier::TIMESTAMP;
                target->at_ts_ms = __builtin_wasm_trunc_saturate_s_i64_f64(ms);
                advance();
            } else if (cur_.kind == TokKind::KW_START) {
                advance();
                expect(TokKind::LPAREN);
                expect(TokKind::RPAREN);
                target->at_mod = AtModifier::START;
            } else if (cur_.kind == TokKind::KW_END) {
                advance();
                expect(TokKind::LPAREN);
                expect(TokKind::RPAREN);
                target->at_mod = AtModifier::END;
            } else {
                has_err_ = true;
            }
        } else {
            break;
        }
    }
}

Expr *Parser::parse_selector(StrSpan metric_name, bool has_metric) {
    Expr *e = arena_->alloc_expr();
    ++nodes_;
    e->kind = ExprKind::VECTOR_SELECTOR;
    e->metric_name = metric_name;

    LabelMatcher tmp[32];
    uint32_t mcount = 0;
    if (has_metric) {
        // Explicit __name__ check implicit in metric_name
    }
    if (match(TokKind::LBRACE)) {
        while (cur_.kind != TokKind::RBRACE && cur_.kind != TokKind::EOF_TOK) {
            if (cur_.kind != TokKind::IDENT && cur_.kind != TokKind::METRIC_IDENT) {
                has_err_ = true;
                break;
            }
            StrSpan lname = cur_.text;
            advance();
            MatchOp mop = MatchOp::EQ;
            switch (cur_.kind) {
                case TokKind::ASSIGN:    mop = MatchOp::EQ; break;
                case TokKind::NEQ:       mop = MatchOp::NEQ; break;
                case TokKind::EQL_REGEX: mop = MatchOp::RE; break;
                case TokKind::NEQ_REGEX: mop = MatchOp::NRE; break;
                default: has_err_ = true; break;
            }
            advance();
            StrSpan lval{};
            if (cur_.kind == TokKind::STRING) {
                lval = cur_.text;
                advance();
            } else {
                has_err_ = true;
            }
            if (mcount < 32) {
                tmp[mcount++] = LabelMatcher{mop, lname, lval};
            }
            if (!match(TokKind::COMMA)) break;
        }
        expect(TokKind::RBRACE);
    }

    e->matcher_count = mcount;
    e->matchers = arena_->alloc_array<LabelMatcher>(mcount);
    for (uint32_t i = 0; i < mcount; ++i) e->matchers[i] = tmp[i];

    if (cur_.kind == TokKind::LBRACKET) {
        advance();
        if (cur_.kind == TokKind::DURATION) {
            int64_t range = cur_.duration_ms;
            advance();
            if (match(TokKind::COLON)) {
                Expr *sub = arena_->alloc_expr();
                ++nodes_;
                sub->kind = ExprKind::SUBQUERY;
                sub->sub_expr = e;
                sub->range_ms = range;
                if (cur_.kind == TokKind::DURATION) {
                    sub->step_ms = cur_.duration_ms;
                    advance();
                }
                expect(TokKind::RBRACKET);
                parse_modifiers(sub);
                return sub;
            }
            expect(TokKind::RBRACKET);
            Expr *mat = arena_->alloc_expr();
            ++nodes_;
            mat->kind = ExprKind::MATRIX_SELECTOR;
            mat->sub_expr = e;
            mat->range_ms = range;
            parse_modifiers(mat);
            return mat;
        }
        has_err_ = true;
        expect(TokKind::RBRACKET);
    }

    parse_modifiers(e);
    return e;
}

Expr *Parser::parse_aggregation(AggOp op) {
    Expr *e = arena_->alloc_expr();
    ++nodes_;
    e->kind = ExprKind::AGGREGATION;
    e->agg_op = op;

    bool mod_first = false;
    if (cur_.kind == TokKind::KW_BY || cur_.kind == TokKind::KW_WITHOUT) {
        mod_first = true;
        e->agg_without = (cur_.kind == TokKind::KW_WITHOUT);
        advance();
        e->grouping = parse_label_list(&e->grouping_count);
    }

    expect(TokKind::LPAREN);
    if (op == AggOp::TOPK || op == AggOp::BOTTOMK || op == AggOp::QUANTILE ||
        op == AggOp::COUNT_VALUES || op == AggOp::LIMITK || op == AggOp::LIMIT_RATIO) {
        e->agg_param = parse_expr(0);
        expect(TokKind::COMMA);
    }
    e->agg_expr = parse_expr(0);
    expect(TokKind::RPAREN);

    if (!mod_first && (cur_.kind == TokKind::KW_BY || cur_.kind == TokKind::KW_WITHOUT)) {
        e->agg_without = (cur_.kind == TokKind::KW_WITHOUT);
        advance();
        e->grouping = parse_label_list(&e->grouping_count);
    }
    return e;
}

Expr *Parser::parse_postfix(Expr *base) {
    while (cur_.kind == TokKind::LBRACKET || cur_.kind == TokKind::KW_OFFSET || cur_.kind == TokKind::AT) {
        if (cur_.kind == TokKind::LBRACKET) {
            advance();
            Expr *sub = arena_->alloc_expr();
            ++nodes_;
            sub->kind = ExprKind::SUBQUERY;
            sub->sub_expr = base;
            if (cur_.kind == TokKind::DURATION) {
                sub->range_ms = cur_.duration_ms;
                advance();
            } else {
                has_err_ = true;
            }
            expect(TokKind::COLON);
            if (cur_.kind == TokKind::DURATION) {
                sub->step_ms = cur_.duration_ms;
                advance();
            }
            expect(TokKind::RBRACKET);
            parse_modifiers(sub);
            base = sub;
        } else {
            parse_modifiers(base);
        }
    }
    return base;
}

Expr *Parser::parse_primary() {
    if (cur_.kind == TokKind::NUMBER) {
        Expr *e = arena_->alloc_expr();
        ++nodes_;
        e->kind = ExprKind::NUMBER;
        e->number_val = cur_.num_val;
        advance();
        return e;
    }
    if (cur_.kind == TokKind::STRING) {
        Expr *e = arena_->alloc_expr();
        ++nodes_;
        e->kind = ExprKind::STRING;
        e->str_val = cur_.text;
        advance();
        return e;
    }
    if (cur_.kind == TokKind::LPAREN) {
        advance();
        Expr *inner = parse_expr(0);
        expect(TokKind::RPAREN);
        Expr *p = arena_->alloc_expr();
        ++nodes_;
        p->kind = ExprKind::PAREN;
        p->sub_expr = inner;
        return parse_postfix(p);
    }
    if (cur_.kind == TokKind::LBRACE) {
        return parse_selector(StrSpan{}, false);
    }
    if (cur_.kind == TokKind::IDENT || cur_.kind == TokKind::METRIC_IDENT) {
        StrSpan name = cur_.text;
        TokKind tk = cur_.kind;
        AggOp agg_op = AggOp::SUM;
        if (tk == TokKind::IDENT && try_agg_op(name, &agg_op)) {
            advance();
            if (cur_.kind == TokKind::LPAREN || cur_.kind == TokKind::KW_BY || cur_.kind == TokKind::KW_WITHOUT) {
                return parse_postfix(parse_aggregation(agg_op));
            }
            // Fallback: used as metric name
            return parse_selector(name, true);
        }
        advance();
        if (cur_.kind == TokKind::LPAREN) {
            advance();
            Expr *call = arena_->alloc_expr();
            ++nodes_;
            call->kind = ExprKind::CALL;
            call->func_name = name;
            Expr *tmp[16];
            uint32_t argc = 0;
            while (cur_.kind != TokKind::RPAREN && cur_.kind != TokKind::EOF_TOK) {
                if (argc < 16) tmp[argc++] = parse_expr(0);
                else parse_expr(0);
                if (!match(TokKind::COMMA)) break;
            }
            expect(TokKind::RPAREN);
            call->arg_count = argc;
            call->args = arena_->alloc_array<Expr *>(argc);
            for (uint32_t i = 0; i < argc; ++i) call->args[i] = tmp[i];
            return parse_postfix(call);
        }
        return parse_selector(name, true);
    }
    has_err_ = true;
    advance();
    return arena_->alloc_expr();
}

Expr *Parser::parse_unary() {
    if (cur_.kind == TokKind::ADD || cur_.kind == TokKind::SUB) {
        bool neg = (cur_.kind == TokKind::SUB);
        advance();
        Expr *u = arena_->alloc_expr();
        ++nodes_;
        u->kind = ExprKind::UNARY;
        u->unary_neg = neg;
        u->sub_expr = parse_unary();
        return u;
    }
    return parse_primary();
}

Expr *Parser::parse_expr(int min_prec) {
    Expr *lhs = parse_unary();
    while (true) {
        BinOp bop = BinOp::ADD;
        bool right_assoc = false;
        bool is_cmp = false;
        int prec = binop_prec(cur_.kind, &bop, &right_assoc, &is_cmp);
        if (prec < min_prec) break;
        advance();

        VectorMatch vm{};
        if (is_cmp && cur_.kind == TokKind::KW_BOOL) {
            vm.return_bool = true;
            advance();
        }
        if (cur_.kind == TokKind::KW_ON || cur_.kind == TokKind::KW_IGNORING) {
            vm.has_on = (cur_.kind == TokKind::KW_ON);
            vm.has_ignoring = !vm.has_on;
            advance();
            vm.match_labels = parse_label_list(&vm.match_label_count);
        }
        if (cur_.kind == TokKind::KW_GROUP_LEFT || cur_.kind == TokKind::KW_GROUP_RIGHT) {
            vm.card = (cur_.kind == TokKind::KW_GROUP_LEFT) ? Cardinality::MANY_TO_ONE : Cardinality::ONE_TO_MANY;
            advance();
            if (cur_.kind == TokKind::LPAREN) {
                vm.include_labels = parse_label_list(&vm.include_label_count);
            }
        }

        int next_min = right_assoc ? prec : (prec + 1);
        Expr *rhs = parse_expr(next_min);
        Expr *bin = arena_->alloc_expr();
        ++nodes_;
        bin->kind = ExprKind::BINARY;
        bin->bin_op = bop;
        bin->lhs = lhs;
        bin->rhs = rhs;
        bin->vmatch = vm;
        lhs = bin;
    }
    return lhs;
}

} // namespace promql
