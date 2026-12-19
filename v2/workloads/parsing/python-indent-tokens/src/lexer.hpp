#pragma once

#include "tokens.hpp"
#include <stdint.h>

namespace py312 {

struct FStringFrame {
    char quote = '"';
    bool triple = false;
    bool raw = false;
    uint16_t brace_depth_at_start = 0;
    bool in_format_spec = false;
    uint16_t expr_brace_depth = 0;
};

struct Lexer {
    static constexpr uint32_t MAX_TOKENS = 4096;
    static constexpr uint32_t MAX_INDENT = 64;
    static constexpr uint32_t MAX_FSTR = 32;

    const char *src = nullptr;
    uint32_t len = 0;
    uint32_t pos = 0;
    uint32_t line = 1;
    uint32_t line_start = 0;

    uint16_t indent_stack[MAX_INDENT]{};
    uint32_t indent_depth = 1;
    uint32_t paren_level = 0;
    bool at_line_start = true;
    uint32_t indent_errors = 0;

    FStringFrame fstack[MAX_FSTR]{};
    uint32_t fdepth = 0;

    Token *tokens = nullptr;
    uint32_t tok_count = 0;

    void tokenize(const char *input, uint32_t input_len, Token *out_buf);

private:
    void emit(TokKind k, const char *p, uint32_t l, double nv = 0.0, bool is_f = false);
    void handle_indentation();
    void lex_number();
    void lex_name_or_prefix();
    void lex_normal_string(char quote, bool triple, bool raw);
    void push_fstring(char quote, bool triple, bool raw);
    void lex_fstring_segment();
    void lex_operator();
};

} // namespace py312
