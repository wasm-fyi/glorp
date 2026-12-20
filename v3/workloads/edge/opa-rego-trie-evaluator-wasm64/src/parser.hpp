#pragma once

#include "ast.hpp"

namespace rego {

class RegoParser {
public:
    explicit RegoParser(Arena &arena) : arena_(arena) {}
    bool parse(StrView source, PolicyModule &out_mod);

private:
    enum class TokKind : uint8_t {
        Eof = 0,
        Ident,
        String,
        Number,
        LBrace,
        RBrace,
        LBracket,
        RBracket,
        LParen,
        RParen,
        Dot,
        Comma,
        Colon,
        Semicolon,
        Assign,   // :=
        Eq,       // ==
        Unify,    // =
        Ne,       // !=
        Lt,       // <
        Le,       // <=
        Gt,       // >
        Ge        // >=
    };

    struct Token {
        TokKind kind = TokKind::Eof;
        StrView text;
        double num_val = 0.0;
    };

    Arena &arena_;
    const char *src_ = nullptr;
    uint32_t len_ = 0;
    uint32_t pos_ = 0;
    Token cur_{};
    bool has_error_ = false;

    // Per-rule variable symbol table
    Vec<StrView> cur_vars_;
    uint32_t wildcard_counter_ = 0;

    void skip_ws_and_comments();
    Token next_token();
    void advance() { cur_ = next_token(); }
    bool match(TokKind k);
    bool expect(TokKind k);
    bool is_kw(const char *kw) const;

    uint16_t intern_var(StrView name);
    uint16_t fresh_wildcard();

    bool parse_rule_or_default(Vec<Rule> &rules, Vec<DefaultDecl> &defaults);
    bool parse_body(Vec<Stmt *> &stmts);
    Stmt *parse_stmt();
    Term *parse_term();
    Term *parse_primary();
};

} // namespace rego
