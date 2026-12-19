#include "nix.h"

typedef enum {
    LEX_CODE = 0,
    LEX_DQUOTE,
    LEX_IND_STR,
    LEX_PATH,
} LexMode;

typedef struct {
    LexMode mode;
    uint32_t brace_depth;
} LexFrame;

static inline bool is_ws(char c) {
    return c == ' ' || c == '\t' || c == '\n' || c == '\r';
}

static inline bool is_digit(char c) {
    return c >= '0' && c <= '9';
}

static inline bool is_id_start(char c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_';
}

static inline bool is_id_cont(char c) {
    return is_id_start(c) || is_digit(c) || c == '\'' || c == '-';
}

static inline bool is_path_char(char c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || is_digit(c) ||
           c == '.' || c == '_' || c == '-' || c == '+' || c == '/';
}

static char *dup_str(const char *s, uint32_t len) {
    char *d = (char *)glorp_malloc(len + 1);
    if (len) memcpy(d, s, len);
    d[len] = '\0';
    return d;
}

static void emit_tok(NixParser *p, NixTokKind kind, const char *s, uint32_t len, uint32_t line) {
    if (p->tok_cnt >= NIX_MAX_TOKENS - 1) {
        p->errors++;
        return;
    }
    NixTok *t = &p->tokens[p->tok_cnt++];
    memset(t, 0, sizeof(*t));
    t->kind = kind;
    t->str = s;
    t->len = len;
    t->line = line;
}

static bool kw_eq(const char *s, uint32_t len, const char *kw) {
    size_t kl = strlen(kw);
    return len == kl && memcmp(s, kw, kl) == 0;
}

// Check if scanning ahead from path-start character looks like a Nix path literal
static bool looks_like_path(const char *s, uint32_t i, uint32_t n) {
    // Starts with ./ or ../ or ~/ or / followed by path char (not /* comment)
    if (s[i] == '/' && i + 1 < n && (s[i + 1] == '*' || s[i + 1] == '/')) return false;
    if (s[i] == '~' && i + 1 < n && s[i + 1] == '/') return true;
    uint32_t j = i;
    bool has_slash = false;
    while (j < n && (is_path_char(s[j]) || (s[j] == '$' && j + 1 < n && s[j + 1] == '{'))) {
        if (s[j] == '/') has_slash = true;
        if (s[j] == '$' && j + 1 < n && s[j + 1] == '{') break;
        j++;
    }
    if (!has_slash) return false;
    // Must not end right before '/' unless followed by ${
    if (j > i && s[j - 1] == '/' && !(j + 1 < n && s[j] == '$' && s[j + 1] == '{')) {
        // Standalone dir/ or a/b/ without trailing component is still path only if >1 char before /
        if (j == i + 1) return false;
    }
    return true;
}

void nix_lex(NixParser *p, const char *src, uint32_t len) {
    p->src = src;
    p->src_len = len;
    p->tokens = (NixTok *)glorp_malloc(NIX_MAX_TOKENS * sizeof(NixTok));
    p->tok_cnt = 0;
    p->pos = 0;
    p->antiquote_depth_max = 0;
    p->errors = 0;

    LexFrame stack[NIX_MAX_STACK];
    uint32_t sp = 1;
    stack[0] = (LexFrame){ LEX_CODE, 0 };

    uint32_t i = 0;
    uint32_t line = 1;
    char *chunk = (char *)glorp_malloc(8192);

    while (i < len) {
        LexFrame *top = &stack[sp - 1];

        if (top->mode == LEX_DQUOTE) {
            uint32_t clen = 0;
            while (i < len && clen < 8190) {
                if (src[i] == '"') {
                    if (clen > 0) emit_tok(p, NT_STR_CHUNK, dup_str(chunk, clen), clen, line);
                    emit_tok(p, NT_STR_END, "\"", 1, line);
                    i++;
                    sp--;
                    break;
                }
                if (src[i] == '$' && i + 1 < len && src[i + 1] == '{') {
                    if (clen > 0) emit_tok(p, NT_STR_CHUNK, dup_str(chunk, clen), clen, line);
                    emit_tok(p, NT_DOLLAR_BRACE, "${", 2, line);
                    i += 2;
                    if (sp < NIX_MAX_STACK) {
                        stack[sp++] = (LexFrame){ LEX_CODE, 0 };
                        if (sp > p->antiquote_depth_max) p->antiquote_depth_max = sp;
                    }
                    break;
                }
                if (src[i] == '\\' && i + 1 < len) {
                    char e = src[i + 1];
                    char out = e;
                    if (e == 'n') out = '\n';
                    else if (e == 't') out = '\t';
                    else if (e == 'r') out = '\r';
                    chunk[clen++] = out;
                    if (e == '\n') line++;
                    i += 2;
                    continue;
                }
                if (src[i] == '\n') line++;
                chunk[clen++] = src[i++];
            }
            continue;
        }

        if (top->mode == LEX_IND_STR) {
            uint32_t clen = 0;
            while (i < len && clen < 8190) {
                if (src[i] == '\'' && i + 1 < len && src[i + 1] == '\'') {
                    if (i + 2 < len && src[i + 2] == '\'') {
                        chunk[clen++] = '\''; chunk[clen++] = '\'';
                        i += 3;
                        continue;
                    }
                    if (i + 2 < len && src[i + 2] == '$') {
                        chunk[clen++] = '$';
                        i += 3;
                        continue;
                    }
                    if (i + 2 < len && src[i + 2] == '\\' && i + 3 < len) {
                        char e = src[i + 3];
                        chunk[clen++] = (e == 'n') ? '\n' : (e == 't' ? '\t' : e);
                        i += 4;
                        continue;
                    }
                    if (clen > 0) emit_tok(p, NT_STR_CHUNK, dup_str(chunk, clen), clen, line);
                    emit_tok(p, NT_STR_END, "''", 2, line);
                    i += 2;
                    sp--;
                    break;
                }
                if (src[i] == '$' && i + 1 < len && src[i + 1] == '{') {
                    if (clen > 0) emit_tok(p, NT_STR_CHUNK, dup_str(chunk, clen), clen, line);
                    emit_tok(p, NT_DOLLAR_BRACE, "${", 2, line);
                    i += 2;
                    if (sp < NIX_MAX_STACK) {
                        stack[sp++] = (LexFrame){ LEX_CODE, 0 };
                        if (sp > p->antiquote_depth_max) p->antiquote_depth_max = sp;
                    }
                    break;
                }
                if (src[i] == '\n') line++;
                chunk[clen++] = src[i++];
            }
            continue;
        }

        if (top->mode == LEX_PATH) {
            uint32_t clen = 0;
            while (i < len && clen < 4096) {
                if (src[i] == '$' && i + 1 < len && src[i + 1] == '{') {
                    if (clen > 0) emit_tok(p, NT_PATH_CHUNK, dup_str(chunk, clen), clen, line);
                    emit_tok(p, NT_DOLLAR_BRACE, "${", 2, line);
                    i += 2;
                    if (sp < NIX_MAX_STACK) {
                        stack[sp++] = (LexFrame){ LEX_CODE, 0 };
                        if (sp > p->antiquote_depth_max) p->antiquote_depth_max = sp;
                    }
                    goto path_next;
                }
                if (!is_path_char(src[i])) break;
                chunk[clen++] = src[i++];
            }
            if (clen > 0) emit_tok(p, NT_PATH_CHUNK, dup_str(chunk, clen), clen, line);
            emit_tok(p, NT_PATH_END, "", 0, line);
            sp--;
        path_next:
            continue;
        }

        // LEX_CODE mode
        while (i < len && is_ws(src[i])) {
            if (src[i] == '\n') line++;
            i++;
        }
        if (i >= len) break;

        if (src[i] == '#') {
            while (i < len && src[i] != '\n') i++;
            continue;
        }
        if (src[i] == '/' && i + 1 < len && src[i + 1] == '*') {
            i += 2;
            while (i + 1 < len && !(src[i] == '*' && src[i + 1] == '/')) {
                if (src[i] == '\n') line++;
                i++;
            }
            if (i + 1 < len) i += 2;
            continue;
        }

        char c = src[i];
        if (c == '"') {
            emit_tok(p, NT_STR_BEGIN, "\"", 1, line);
            i++;
            if (sp < NIX_MAX_STACK) stack[sp++] = (LexFrame){ LEX_DQUOTE, 0 };
            continue;
        }
        if (c == '\'' && i + 1 < len && src[i + 1] == '\'') {
            emit_tok(p, NT_IND_STR_BEGIN, "''", 2, line);
            i += 2;
            if (sp < NIX_MAX_STACK) stack[sp++] = (LexFrame){ LEX_IND_STR, 0 };
            continue;
        }
        if (c == '$' && i + 1 < len && src[i + 1] == '{') {
            emit_tok(p, NT_DOLLAR_BRACE, "${", 2, line);
            i += 2;
            if (sp < NIX_MAX_STACK) {
                stack[sp++] = (LexFrame){ LEX_CODE, 0 };
                if (sp > p->antiquote_depth_max) p->antiquote_depth_max = sp;
            }
            continue;
        }
        if (c == '{') {
            top->brace_depth++;
            emit_tok(p, NT_LBRACE, "{", 1, line);
            i++;
            continue;
        }
        if (c == '}') {
            if (top->brace_depth > 0) {
                top->brace_depth--;
                emit_tok(p, NT_RBRACE, "}", 1, line);
            } else if (sp > 1) {
                // Closing antiquotation ${ ... }
                emit_tok(p, NT_RBRACE, "}", 1, line);
                sp--;
            } else {
                emit_tok(p, NT_RBRACE, "}", 1, line);
                p->errors++;
            }
            i++;
            continue;
        }

        // Check paths (./..., /..., ~/..., a/b) before operators / identifiers
        if ((c == '.' && i + 1 < len && (src[i + 1] == '/' || (src[i + 1] == '.' && i + 2 < len && src[i + 2] == '/'))) ||
            (c == '/' && looks_like_path(src, i, len)) ||
            (c == '~' && i + 1 < len && src[i + 1] == '/')) {
            if (sp < NIX_MAX_STACK) stack[sp++] = (LexFrame){ LEX_PATH, 0 };
            continue;
        }

        // Search path <nixpkgs> or <nixpkgs/lib>
        if (c == '<' && i + 1 < len && is_id_start(src[i + 1])) {
            uint32_t j = i + 1;
            while (j < len && (is_path_char(src[j]) || src[j] == '-')) j++;
            if (j < len && src[j] == '>') {
                emit_tok(p, NT_SEARCH_PATH, dup_str(src + i + 1, j - i - 1), j - i - 1, line);
                i = j + 1;
                continue;
            }
        }

        // Multi-char operators
        if (c == '.' && i + 2 < len && src[i + 1] == '.' && src[i + 2] == '.') { emit_tok(p, NT_ELLIPSIS, "...", 3, line); i += 3; continue; }
        if (c == '-' && i + 1 < len && src[i + 1] == '>') { emit_tok(p, NT_IMPL, "->", 2, line); i += 2; continue; }
        if (c == '|' && i + 1 < len && src[i + 1] == '|') { emit_tok(p, NT_OR_OP, "||", 2, line); i += 2; continue; }
        if (c == '&' && i + 1 < len && src[i + 1] == '&') { emit_tok(p, NT_AND_OP, "&&", 2, line); i += 2; continue; }
        if (c == '=' && i + 1 < len && src[i + 1] == '=') { emit_tok(p, NT_EQ, "==", 2, line); i += 2; continue; }
        if (c == '!' && i + 1 < len && src[i + 1] == '=') { emit_tok(p, NT_NEQ, "!=", 2, line); i += 2; continue; }
        if (c == '<' && i + 1 < len && src[i + 1] == '=') { emit_tok(p, NT_LE, "<=", 2, line); i += 2; continue; }
        if (c == '>' && i + 1 < len && src[i + 1] == '=') { emit_tok(p, NT_GE, ">=", 2, line); i += 2; continue; }
        if (c == '/' && i + 1 < len && src[i + 1] == '/') { emit_tok(p, NT_UPDATE, "//", 2, line); i += 2; continue; }
        if (c == '+' && i + 1 < len && src[i + 1] == '+') { emit_tok(p, NT_CONCAT, "++", 2, line); i += 2; continue; }

        // Single-char punctuation / ops
        if (c == '[') { emit_tok(p, NT_LBRACK, "[", 1, line); i++; continue; }
        if (c == ']') { emit_tok(p, NT_RBRACK, "]", 1, line); i++; continue; }
        if (c == '(') { emit_tok(p, NT_LPAREN, "(", 1, line); i++; continue; }
        if (c == ')') { emit_tok(p, NT_RPAREN, ")", 1, line); i++; continue; }
        if (c == ';') { emit_tok(p, NT_SEMI, ";", 1, line); i++; continue; }
        if (c == ':') { emit_tok(p, NT_COLON, ":", 1, line); i++; continue; }
        if (c == ',') { emit_tok(p, NT_COMMA, ",", 1, line); i++; continue; }
        if (c == '.') { emit_tok(p, NT_DOT, ".", 1, line); i++; continue; }
        if (c == '@') { emit_tok(p, NT_AT, "@", 1, line); i++; continue; }
        if (c == '?') { emit_tok(p, NT_QMARK, "?", 1, line); i++; continue; }
        if (c == '=') { emit_tok(p, NT_ASSIGN, "=", 1, line); i++; continue; }
        if (c == '+') { emit_tok(p, NT_PLUS, "+", 1, line); i++; continue; }
        if (c == '-') { emit_tok(p, NT_MINUS, "-", 1, line); i++; continue; }
        if (c == '*') { emit_tok(p, NT_MUL, "*", 1, line); i++; continue; }
        if (c == '/') { emit_tok(p, NT_DIV, "/", 1, line); i++; continue; }
        if (c == '!') { emit_tok(p, NT_NOT, "!", 1, line); i++; continue; }
        if (c == '<') { emit_tok(p, NT_LT, "<", 1, line); i++; continue; }
        if (c == '>') { emit_tok(p, NT_GT, ">", 1, line); i++; continue; }

        if (is_digit(c)) {
            uint32_t st = i;
            bool is_float = false;
            int64_t iv = 0;
            double fv = 0.0;
            while (i < len && is_digit(src[i])) {
                int d = src[i] - '0';
                iv = iv * 10 + d;
                fv = fv * 10.0 + (double)d;
                i++;
            }
            if (i < len && src[i] == '.' && i + 1 < len && is_digit(src[i + 1])) {
                is_float = true;
                i++;
                double frac = 0.1;
                while (i < len && is_digit(src[i])) {
                    fv += (double)(src[i] - '0') * frac;
                    frac *= 0.1;
                    i++;
                }
            }
            emit_tok(p, is_float ? NT_FLOAT : NT_INT, src + st, i - st, line);
            NixTok *last = &p->tokens[p->tok_cnt - 1];
            last->i64_val = iv;
            last->f64_val = fv;
            continue;
        }

        if (is_id_start(c)) {
            uint32_t st = i;
            while (i < len && is_id_cont(src[i])) i++;
            // Check relative path starting with identifier (e.g. pkgs/hello.nix)
            if (i < len && src[i] == '/' && looks_like_path(src, st, len)) {
                i = st;
                if (sp < NIX_MAX_STACK) stack[sp++] = (LexFrame){ LEX_PATH, 0 };
                continue;
            }
            uint32_t id_len = i - st;
            const char *id_s = dup_str(src + st, id_len);
            NixTokKind k = NT_ID;
            if      (kw_eq(id_s, id_len, "let"))     k = NT_KW_LET;
            else if (kw_eq(id_s, id_len, "in"))      k = NT_KW_IN;
            else if (kw_eq(id_s, id_len, "rec"))     k = NT_KW_REC;
            else if (kw_eq(id_s, id_len, "with"))    k = NT_KW_WITH;
            else if (kw_eq(id_s, id_len, "inherit")) k = NT_KW_INHERIT;
            else if (kw_eq(id_s, id_len, "assert"))  k = NT_KW_ASSERT;
            else if (kw_eq(id_s, id_len, "if"))      k = NT_KW_IF;
            else if (kw_eq(id_s, id_len, "then"))    k = NT_KW_THEN;
            else if (kw_eq(id_s, id_len, "else"))    k = NT_KW_ELSE;
            else if (kw_eq(id_s, id_len, "or"))      k = NT_KW_OR;
            emit_tok(p, k, id_s, id_len, line);
            continue;
        }

        p->errors++;
        i++;
    }
    emit_tok(p, NT_EOF, "", 0, line);
}
