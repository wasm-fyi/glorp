#pragma once

#include "ast.hpp"
#include "lexer.hpp"

namespace promql {

class Parser {
public:
    Parser(const char *src, uint32_t len, AstArena *arena);

    Expr *parse();
    bool has_error() const { return has_err_; }
    uint32_t node_count() const { return nodes_; }

private:
    Lexer lex_;
    AstArena *arena_;
    Token cur_;
    bool has_err_ = false;
    uint32_t nodes_ = 0;

    void advance() { cur_ = lex_.next(); }
    bool match(TokKind k);
    bool expect(TokKind k);

    Expr *parse_expr(int min_prec);
    Expr *parse_unary();
    Expr *parse_postfix(Expr *base);
    Expr *parse_primary();
    Expr *parse_selector(StrSpan metric_name, bool has_metric);
    Expr *parse_aggregation(AggOp op);
    StrSpan *parse_label_list(uint32_t *out_count);
    void parse_modifiers(Expr *target);
};

} // namespace promql
