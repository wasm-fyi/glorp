#include "dotenv.hpp"
#include "glorp_shim.h"

namespace {

constexpr size_t MAX_VAL_LEN = 2048;

inline bool is_hspace(char c) {
    return c == ' ' || c == '\t';
}

inline bool is_ident_char(char c) {
    return (c >= 'A' && c <= 'Z') ||
           (c >= 'a' && c <= 'z') ||
           (c >= '0' && c <= '9') ||
           c == '_';
}

struct StrBuf {
    char data[MAX_VAL_LEN];
    size_t len = 0;

    void push(char c) {
        if (len + 1 < MAX_VAL_LEN) data[len++] = c;
    }

    void append(const char *s, size_t n) {
        for (size_t i = 0; i < n; i++) push(s[i]);
    }
};

void expand_vars(const char *src, size_t len, StrBuf &out, DotenvStats &stats, int depth) {
    if (depth > 8) return;
    size_t i = 0;
    while (i < len) {
        char c = src[i];
        if (c == '\\' && i + 1 < len && src[i + 1] == '$') {
            out.push('$');
            i += 2;
            continue;
        }
        if (c == '$' && i + 1 < len) {
            if (src[i + 1] == '{') {
                // Parse ${VAR...} with matching brace depth
                size_t start = i + 2;
                size_t j = start;
                int bdepth = 1;
                while (j < len && bdepth > 0) {
                    if (src[j] == '\\' && j + 1 < len) {
                        j += 2;
                        continue;
                    }
                    if (src[j] == '{') bdepth++;
                    else if (src[j] == '}') {
                        bdepth--;
                        if (bdepth == 0) break;
                    }
                    j++;
                }
                if (bdepth != 0) {
                    // Unclosed brace: emit literally
                    out.push(c);
                    i++;
                    continue;
                }
                // Split VAR and optional operator (:-, -, :=, =, :+, +, :?, ?)
                size_t op_pos = start;
                while (op_pos < j && is_ident_char(src[op_pos])) op_pos++;

                const char *vname = src + start;
                int32_t vlen = static_cast<int32_t>(op_pos - start);
                char val_buf[MAX_VAL_LEN];
                int32_t got_len = env_bank_get(vname, vlen, val_buf, MAX_VAL_LEN);
                bool is_set = (got_len >= 0);
                bool is_nonempty = (got_len > 0);
                stats.expansions++;

                if (op_pos == j) {
                    if (is_set) out.append(val_buf, static_cast<size_t>(got_len));
                } else {
                    bool colon = false;
                    char op = src[op_pos];
                    size_t arg_start = op_pos + 1;
                    if (op == ':' && op_pos + 1 < j) {
                        colon = true;
                        op = src[op_pos + 1];
                        arg_start = op_pos + 2;
                    }
                    bool use_fallback = colon ? !is_nonempty : !is_set;

                    StrBuf arg_exp;
                    expand_vars(src + arg_start, j - arg_start, arg_exp, stats, depth + 1);

                    if (op == '-') {
                        if (use_fallback) {
                            stats.fallback_hits++;
                            out.append(arg_exp.data, arg_exp.len);
                        } else if (is_set) {
                            out.append(val_buf, static_cast<size_t>(got_len));
                        }
                    } else if (op == '=') {
                        if (use_fallback) {
                            stats.assign_defaults++;
                            env_bank_put(vname, vlen, arg_exp.data, static_cast<int32_t>(arg_exp.len));
                            out.append(arg_exp.data, arg_exp.len);
                        } else if (is_set) {
                            out.append(val_buf, static_cast<size_t>(got_len));
                        }
                    } else if (op == '+') {
                        if (!use_fallback) {
                            stats.alt_hits++;
                            out.append(arg_exp.data, arg_exp.len);
                        }
                    } else if (op == '?') {
                        if (use_fallback) {
                            stats.diag_errors++;
                            out.append("ERR:", 4);
                            out.append(arg_exp.data, arg_exp.len);
                        } else if (is_set) {
                            out.append(val_buf, static_cast<size_t>(got_len));
                        }
                    } else {
                        if (is_set) out.append(val_buf, static_cast<size_t>(got_len));
                    }
                }
                i = j + 1;
                continue;
            } else if (is_ident_char(src[i + 1])) {
                size_t start = i + 1;
                size_t j = start;
                while (j < len && is_ident_char(src[j])) j++;
                char val_buf[MAX_VAL_LEN];
                int32_t got_len = env_bank_get(src + start, static_cast<int32_t>(j - start), val_buf, MAX_VAL_LEN);
                stats.expansions++;
                if (got_len > 0) {
                    out.append(val_buf, static_cast<size_t>(got_len));
                }
                i = j;
                continue;
            }
        }
        out.push(c);
        i++;
    }
}

} // namespace

void dotenv_parse_buffer(const char *src, size_t len, bool allow_override, DotenvStats &stats) {
    size_t i = 0;
    while (i < len) {
        // Skip leading whitespace and blank lines
        while (i < len && (is_hspace(src[i]) || src[i] == '\n' || src[i] == '\r')) i++;
        if (i >= len) break;

        // Comment line
        if (src[i] == '#') {
            while (i < len && src[i] != '\n') i++;
            continue;
        }

        // Optional 'export ' prefix
        if (i + 7 <= len &&
            src[i] == 'e' && src[i + 1] == 'x' && src[i + 2] == 'p' &&
            src[i + 3] == 'o' && src[i + 4] == 'r' && src[i + 5] == 't' &&
            is_hspace(src[i + 6])) {
            i += 7;
            while (i < len && is_hspace(src[i])) i++;
        }

        // Key name
        size_t k_start = i;
        while (i < len && (is_ident_char(src[i]) || src[i] == '.' || src[i] == '-')) i++;
        size_t k_end = i;

        while (i < len && is_hspace(src[i])) i++;
        if (i >= len || src[i] != '=' || k_end == k_start) {
            while (i < len && src[i] != '\n') i++;
            continue;
        }
        i++; // skip '='
        while (i < len && is_hspace(src[i])) i++;

        StrBuf val;
        if (i < len && (src[i] == '\'' || src[i] == '"' || src[i] == '`')) {
            char quote = src[i++];
            StrBuf raw;
            while (i < len) {
                char ch = src[i++];
                if (ch == quote) break;
                if (quote == '"' && ch == '\\' && i < len) {
                    char esc = src[i++];
                    if (esc == 'n') raw.push('\n');
                    else if (esc == 'r') raw.push('\r');
                    else if (esc == 't') raw.push('\t');
                    else if (esc == '$') { raw.push('\\'); raw.push('$'); }
                    else raw.push(esc);
                } else {
                    raw.push(ch);
                }
            }
            // Skip remainder of line after closing quote
            while (i < len && src[i] != '\n') i++;

            if (quote == '\'') {
                // Single quotes: literal, no interpolation
                val.append(raw.data, raw.len);
            } else {
                // Double quotes & backticks: expand ${VAR:-default}
                expand_vars(raw.data, raw.len, val, stats, 0);
            }
        } else {
            // Unquoted value: strip inline # comment and trailing whitespace
            size_t v_start = i;
            while (i < len && src[i] != '\n' && src[i] != '\r') {
                if (src[i] == '#' && i > v_start && is_hspace(src[i - 1])) {
                    size_t v_end = i;
                    while (i < len && src[i] != '\n') i++;
                    i--; // re-align for trimming below
                    // Trim trailing spaces
                    while (v_end > v_start && is_hspace(src[v_end - 1])) v_end--;
                    expand_vars(src + v_start, v_end - v_start, val, stats, 0);
                    v_start = len + 1; // mark handled
                    break;
                }
                i++;
            }
            if (v_start <= len) {
                size_t v_end = i;
                while (v_end > v_start && is_hspace(src[v_end - 1])) v_end--;
                expand_vars(src + v_start, v_end - v_start, val, stats, 0);
            }
            if (i < len && src[i] == '\r') i++;
            if (i < len && src[i] == '\n') i++;
        }

        const char *k_ptr = src + k_start;
        int32_t k_len = static_cast<int32_t>(k_end - k_start);

        if (!allow_override) {
            char dummy[8];
            if (env_bank_get(k_ptr, k_len, dummy, sizeof(dummy)) >= 0) {
                continue;
            }
        }
        env_bank_put(k_ptr, k_len, val.data, static_cast<int32_t>(val.len));
        stats.parsed_vars++;
    }
}
