#pragma once

#include "ast.hpp"
#include "tokens.hpp"

namespace py312 {

class PrattParser {
public:
    PrattParser(const Token *toks, uint32_t count, AstArena *arena);

    AstNode *parse_module();
    AstNode *parse_expr(int min_bp);

    uint32_t node_count() const { return nodes_; }
    uint32_t error_count() const { return errors_; }

    // Exposed for Pratt table callbacks
    const Token &peek() const { return toks_[pos_]; }
    const Token &advance();
    bool match(TokKind k);
    bool expect(TokKind k);
    AstNode *make_node(NodeKind k);

private:
    const Token *toks_;
    uint32_t count_;
    uint32_t pos_ = 0;
    AstArena *arena_;
    uint32_t nodes_ = 0;
    uint32_t errors_ = 0;

    AstNode *parse_stmt();
    AstNode *parse_block();
    AstNode *parse_if();
    AstNode *parse_def(bool is_async);
    AstNode *parse_class();
    AstNode *parse_for();
    AstNode *parse_while();
    AstNode *parse_match();
    AstNode *parse_fstring();
};

} // namespace py312
