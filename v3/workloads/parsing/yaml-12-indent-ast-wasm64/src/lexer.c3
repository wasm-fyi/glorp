module lexer;

import types;

fn bool is_space(char c) @inline {
    return c == ' ' || c == '\t';
}

fn bool is_newline(char c) @inline {
    return c == '\n' || c == '\r';
}

fn bool is_ws_or_nl(char c) @inline {
    return is_space(c) || is_newline(c);
}

fn bool is_flow_indicator(char c) @inline {
    return c == '[' || c == ']' || c == '{' || c == '}' || c == ',';
}

fn bool is_word_boundary(char* src, uint len, uint pos) @inline {
    return pos >= len || is_ws_or_nl(src[pos]);
}

fn bool is_doc_marker(char* src, uint len, uint pos, char ch) {
    if (pos + 3 > len) return false;
    return src[pos] == ch && src[pos + 1] == ch && src[pos + 2] == ch && is_word_boundary(src, len, pos + 3);
}

fn LexState skip_ws_and_comments(char* src, uint len, LexState st) {
    while (st.pos < len) {
        if (st.at_line_start) {
            uint ind = 0;
            uint p = st.pos;
            while (p < len && src[p] == ' ') {
                ind++;
                p++;
            }
            if (p < len && (src[p] == '\n' || src[p] == '\r')) {
                st.pos = p + 1;
                if (src[p] == '\r' && st.pos < len && src[st.pos] == '\n') st.pos++;
                st.line++;
                st.indent = 0;
                st.at_line_start = true;
                continue;
            }
            if (p < len && src[p] == '#') {
                p++;
                while (p < len && src[p] != '\n' && src[p] != '\r') p++;
                st.pos = p;
                if (st.pos < len) {
                    if (src[st.pos] == '\r' && st.pos + 1 < len && src[st.pos + 1] == '\n') { st.pos += 2; }
                    else { st.pos++; }
                    st.line++;
                }
                st.indent = 0;
                st.at_line_start = true;
                continue;
            }
            st.pos = p;
            st.indent = ind;
            st.at_line_start = false;
            break;
        } else {
            char c = src[st.pos];
            if (c == ' ' || c == '\t') {
                st.pos++;
                continue;
            }
            if (c == '\n' || c == '\r') {
                st.pos++;
                if (c == '\r' && st.pos < len && src[st.pos] == '\n') st.pos++;
                st.line++;
                st.at_line_start = true;
                continue;
            }
            if (c == '#' && (st.pos == 0 || is_ws_or_nl(src[st.pos - 1]))) {
                while (st.pos < len && src[st.pos] != '\n' && src[st.pos] != '\r') st.pos++;
                continue;
            }
            break;
        }
    }
    return st;
}

fn uint hex_val(char c) @inline {
    if (c >= '0' && c <= '9') return (uint)(c - '0');
    if (c >= 'a' && c <= 'f') return (uint)(c - 'a' + 10);
    if (c >= 'A' && c <= 'F') return (uint)(c - 'A' + 10);
    return 0;
}

fn bool is_hex(char c) @inline {
    return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
}

fn uint push_utf8(types::YamlStream* ys, uint cp) {
    if (ys.pool_len + 4 > types::STR_POOL_CAP) return 0;
    uint added = 0;
    if (cp < 0x80) {
        ys.pool[ys.pool_len++] = (char)cp;
        added = 1;
    } else if (cp < 0x800) {
        ys.pool[ys.pool_len++] = (char)(0xC0 | (cp >> 6));
        ys.pool[ys.pool_len++] = (char)(0x80 | (cp & 0x3F));
        added = 2;
    } else {
        ys.pool[ys.pool_len++] = (char)(0xE0 | (cp >> 12));
        ys.pool[ys.pool_len++] = (char)(0x80 | ((cp >> 6) & 0x3F));
        ys.pool[ys.pool_len++] = (char)(0x80 | (cp & 0x3F));
        added = 3;
    }
    return added;
}

fn TokenState lex_single_quoted(types::YamlStream* ys, char* src, uint len, LexState st, uint tok_indent, uint tok_line) {
    uint start = st.pos;
    st.pos++; // skip opening '\''
    uint pool_start = ys.pool_len;
    while (st.pos < len) {
        char c = src[st.pos];
        if (c == '\'') {
            if (st.pos + 1 < len && src[st.pos + 1] == '\'') {
                if (ys.pool_len < types::STR_POOL_CAP) ys.pool[ys.pool_len++] = '\'';
                st.pos += 2;
                continue;
            }
            st.pos++;
            Token t = {
                .kind = TOK_SCALAR_SINGLE,
                .start = start,
                .len = st.pos - start,
                .indent = tok_indent,
                .line = tok_line,
                .pool_off = pool_start,
                .pool_len = ys.pool_len - pool_start,
                .has_pool = true,
            };
            return { t, st };
        }
        if (c == '\n' || c == '\r') {
            if (c == '\r' && st.pos + 1 < len && src[st.pos + 1] == '\n') st.pos++;
            st.pos++;
            st.line++;
            while (st.pos < len && is_space(src[st.pos])) st.pos++;
            if (ys.pool_len < types::STR_POOL_CAP) ys.pool[ys.pool_len++] = ' ';
            continue;
        }
        if (ys.pool_len < types::STR_POOL_CAP) ys.pool[ys.pool_len++] = c;
        st.pos++;
    }
    Token err = { .kind = TOK_ERROR, .start = start, .len = st.pos - start, .indent = tok_indent, .line = tok_line };
    return { err, st };
}

fn TokenState lex_double_quoted(types::YamlStream* ys, char* src, uint len, LexState st, uint tok_indent, uint tok_line) {
    uint start = st.pos;
    st.pos++; // skip opening '"'
    uint pool_start = ys.pool_len;
    while (st.pos < len) {
        char c = src[st.pos];
        if (c == '"') {
            st.pos++;
            Token t = {
                .kind = TOK_SCALAR_DOUBLE,
                .start = start,
                .len = st.pos - start,
                .indent = tok_indent,
                .line = tok_line,
                .pool_off = pool_start,
                .pool_len = ys.pool_len - pool_start,
                .has_pool = true,
            };
            return { t, st };
        }
        if (c == '\\' && st.pos + 1 < len) {
            char esc = src[st.pos + 1];
            st.pos += 2;
            char out_c = esc;
            bool emit_byte = true;
            switch (esc) {
                case 'n': out_c = '\n';
                case 't': out_c = '\t';
                case 'r': out_c = '\r';
                case '0': out_c = 0;
                case '\\': out_c = '\\';
                case '"': out_c = '"';
                case '/': out_c = '/';
                case ' ': out_c = ' ';
                case 'x': {
                    if (st.pos + 2 <= len && is_hex(src[st.pos]) && is_hex(src[st.pos + 1])) {
                        out_c = (char)((hex_val(src[st.pos]) << 4) | hex_val(src[st.pos + 1]));
                        st.pos += 2;
                    }
                }
                case 'u': {
                    if (st.pos + 4 <= len && is_hex(src[st.pos]) && is_hex(src[st.pos + 1]) &&
                        is_hex(src[st.pos + 2]) && is_hex(src[st.pos + 3])) {
                        uint cp = (hex_val(src[st.pos]) << 12) | (hex_val(src[st.pos + 1]) << 8) |
                                  (hex_val(src[st.pos + 2]) << 4) | hex_val(src[st.pos + 3]);
                        st.pos += 4;
                        push_utf8(ys, cp);
                        emit_byte = false;
                    }
                }
                default: break;
            }
            if (emit_byte && ys.pool_len < types::STR_POOL_CAP) {
                ys.pool[ys.pool_len++] = out_c;
            }
            continue;
        }
        if (c == '\n' || c == '\r') {
            if (c == '\r' && st.pos + 1 < len && src[st.pos + 1] == '\n') st.pos++;
            st.pos++;
            st.line++;
            while (st.pos < len && is_space(src[st.pos])) st.pos++;
            if (ys.pool_len < types::STR_POOL_CAP) ys.pool[ys.pool_len++] = ' ';
            continue;
        }
        if (ys.pool_len < types::STR_POOL_CAP) ys.pool[ys.pool_len++] = c;
        st.pos++;
    }
    Token err = { .kind = TOK_ERROR, .start = start, .len = st.pos - start, .indent = tok_indent, .line = tok_line };
    return { err, st };
}

fn TokenState lex_block_scalar(types::YamlStream* ys, char* src, uint len, LexState st, uint tok_indent, uint tok_line, uint min_parent_indent) {
    uint start = st.pos;
    bool is_folded = (src[st.pos] == '>');
    st.pos++;

    int chomp = 0; // 0=clip, 1=strip('-'), 2=keep('+')
    int explicit_ind = 0;
    for (int k = 0; k < 2 && st.pos < len; k++) {
        char c = src[st.pos];
        if (c == '-') { chomp = 1; st.pos++; }
        else if (c == '+') { chomp = 2; st.pos++; }
        else if (c >= '1' && c <= '9') { explicit_ind = (int)(c - '0'); st.pos++; }
    }
    // Skip trailing spaces/comment on header line
    while (st.pos < len && src[st.pos] != '\n' && src[st.pos] != '\r') st.pos++;
    if (st.pos < len) {
        if (src[st.pos] == '\r' && st.pos + 1 < len && src[st.pos + 1] == '\n') st.pos++;
        st.pos++;
        st.line++;
    }

    uint block_indent = 0;
    if (explicit_ind > 0) {
        block_indent = min_parent_indent + (uint)explicit_ind;
    } else {
        // Detect block indent from first non-empty line
        uint scan = st.pos;
        while (scan < len) {
            uint sp = 0;
            while (scan < len && src[scan] == ' ') { sp++; scan++; }
            if (scan < len && (src[scan] == '\n' || src[scan] == '\r')) {
                if (src[scan] == '\r' && scan + 1 < len && src[scan + 1] == '\n') scan++;
                scan++;
                continue;
            }
            block_indent = sp;
            break;
        }
        if (block_indent <= min_parent_indent && st.pos < len) {
            block_indent = min_parent_indent + 1;
        }
    }

    uint pool_start = ys.pool_len;
    uint trailing_nls = 0;
    bool have_content = false;
    bool prev_was_more_indented = false;

    while (st.pos < len) {
        uint line_start = st.pos;
        uint sp = 0;
        while (st.pos < len && src[st.pos] == ' ') { sp++; st.pos++; }

        // Blank line
        if (st.pos >= len || src[st.pos] == '\n' || src[st.pos] == '\r') {
            if (st.pos < len) {
                if (src[st.pos] == '\r' && st.pos + 1 < len && src[st.pos + 1] == '\n') st.pos++;
                st.pos++;
                st.line++;
            }
            trailing_nls++;
            continue;
        }

        // Dedented out of block scalar
        if (sp < block_indent) {
            st.pos = line_start;
            break;
        }

        uint content_start = line_start + block_indent;
        uint extra_sp = sp - block_indent;
        uint line_end = st.pos;
        while (line_end < len && src[line_end] != '\n' && src[line_end] != '\r') line_end++;

        if (have_content) {
            if (!is_folded) {
                for (uint n = 0; n <= trailing_nls; n++) {
                    if (ys.pool_len < types::STR_POOL_CAP) ys.pool[ys.pool_len++] = '\n';
                }
            } else {
                if (trailing_nls > 0) {
                    for (uint n = 0; n < trailing_nls; n++) {
                        if (ys.pool_len < types::STR_POOL_CAP) ys.pool[ys.pool_len++] = '\n';
                    }
                } else if (extra_sp > 0 || prev_was_more_indented) {
                    if (ys.pool_len < types::STR_POOL_CAP) ys.pool[ys.pool_len++] = '\n';
                } else {
                    if (ys.pool_len < types::STR_POOL_CAP) ys.pool[ys.pool_len++] = ' ';
                }
            }
        }
        trailing_nls = 0;
        have_content = true;
        prev_was_more_indented = (extra_sp > 0);

        for (uint p = content_start; p < line_end; p++) {
            if (ys.pool_len < types::STR_POOL_CAP) ys.pool[ys.pool_len++] = src[p];
        }

        st.pos = line_end;
        if (st.pos < len) {
            if (src[st.pos] == '\r' && st.pos + 1 < len && src[st.pos + 1] == '\n') st.pos++;
            st.pos++;
            st.line++;
        }
    }

    // Chomping rules
    if (have_content) {
        if (chomp == 0) {
            if (ys.pool_len < types::STR_POOL_CAP) ys.pool[ys.pool_len++] = '\n';
        } else if (chomp == 2) {
            for (uint n = 0; n <= trailing_nls; n++) {
                if (ys.pool_len < types::STR_POOL_CAP) ys.pool[ys.pool_len++] = '\n';
            }
        }
    }

    st.at_line_start = true;
    st.indent = 0;
    Token t = {
        .kind = is_folded ? TOK_SCALAR_FOLDED : TOK_SCALAR_LITERAL,
        .start = start,
        .len = st.pos - start,
        .indent = tok_indent,
        .line = tok_line,
        .pool_off = pool_start,
        .pool_len = ys.pool_len - pool_start,
        .has_pool = true,
    };
    return { t, st };
}

// Multi-value lexer entry point returning (Token, LexState)
fn TokenState next_token(types::YamlStream* ys, char* src, uint len, LexState st_in, uint block_parent_indent) {
    LexState st = skip_ws_and_comments(src, len, st_in);
    if (st.pos >= len) {
        Token t = { .kind = TOK_EOF, .start = st.pos, .len = 0, .indent = st.indent, .line = st.line };
        return { t, st };
    }

    uint tok_indent = st.indent;
    uint tok_line = st.line;
    uint start = st.pos;
    char c = src[start];

    if (tok_indent == 0 && is_doc_marker(src, len, start, '-')) {
        st.pos += 3;
        Token t = { .kind = TOK_DOC_START, .start = start, .len = 3, .indent = 0, .line = tok_line };
        return { t, st };
    }
    if (tok_indent == 0 && is_doc_marker(src, len, start, '.')) {
        st.pos += 3;
        Token t = { .kind = TOK_DOC_END, .start = start, .len = 3, .indent = 0, .line = tok_line };
        return { t, st };
    }

    if (c == '[' || c == ']' || c == '{' || c == '}' || c == ',') {
        st.pos++;
        TokenKind k = TOK_FLOW_COMMA;
        if (c == '[') { k = TOK_FLOW_LBRACK; st.flow_depth++; }
        else if (c == ']') { k = TOK_FLOW_RBRACK; if (st.flow_depth > 0) { st.flow_depth--; } }
        else if (c == '{') { k = TOK_FLOW_LBRACE; st.flow_depth++; }
        else if (c == '}') { k = TOK_FLOW_RBRACE; if (st.flow_depth > 0) { st.flow_depth--; } }
        Token t = { .kind = k, .start = start, .len = 1, .indent = tok_indent, .line = tok_line };
        return { t, st };
    }

    if (st.flow_depth == 0 && c == '-' && is_word_boundary(src, len, start + 1)) {
        st.pos++;
        Token t = { .kind = TOK_SEQ_DASH, .start = start, .len = 1, .indent = tok_indent, .line = tok_line };
        return { t, st };
    }
    if (st.flow_depth == 0 && c == '?' && is_word_boundary(src, len, start + 1)) {
        st.pos++;
        Token t = { .kind = TOK_KEY_QMARK, .start = start, .len = 1, .indent = tok_indent, .line = tok_line };
        return { t, st };
    }
    if (c == ':' && (is_word_boundary(src, len, start + 1) || (st.flow_depth > 0 && is_flow_indicator(src[start + 1])))) {
        st.pos++;
        Token t = { .kind = TOK_MAP_COLON, .start = start, .len = 1, .indent = tok_indent, .line = tok_line };
        return { t, st };
    }

    if (c == '&' || c == '*') {
        st.pos++;
        uint nstart = st.pos;
        while (st.pos < len && !is_ws_or_nl(src[st.pos]) && !is_flow_indicator(src[st.pos])) {
            st.pos++;
        }
        types::StrRef sr = types::pool_push_bytes(ys, src + nstart, st.pos - nstart);
        Token t = {
            .kind = (c == '&') ? TOK_ANCHOR : TOK_ALIAS,
            .start = start,
            .len = st.pos - start,
            .indent = tok_indent,
            .line = tok_line,
            .pool_off = sr.off,
            .pool_len = sr.len,
            .has_pool = true,
        };
        return { t, st };
    }

    if (c == '!') {
        while (st.pos < len && !is_ws_or_nl(src[st.pos])) st.pos++;
        types::StrRef sr = types::pool_push_bytes(ys, src + start, st.pos - start);
        Token t = {
            .kind = TOK_TAG,
            .start = start,
            .len = st.pos - start,
            .indent = tok_indent,
            .line = tok_line,
            .pool_off = sr.off,
            .pool_len = sr.len,
            .has_pool = true,
        };
        return { t, st };
    }

    if (c == '\'') {
        return lex_single_quoted(ys, src, len, st, tok_indent, tok_line);
    }
    if (c == '"') {
        return lex_double_quoted(ys, src, len, st, tok_indent, tok_line);
    }
    if (st.flow_depth == 0 && (c == '|' || c == '>')) {
        return lex_block_scalar(ys, src, len, st, tok_indent, tok_line, block_parent_indent);
    }

    // Plain scalar: stop before `: ` (or `:` in flow), ` #`, newline, or flow delimiters
    while (st.pos < len) {
        char ch = src[st.pos];
        if (ch == '\n' || ch == '\r') break;
        if (st.flow_depth > 0 && is_flow_indicator(ch)) break;
        if (ch == ':' && (is_word_boundary(src, len, st.pos + 1) || (st.flow_depth > 0 && is_flow_indicator(src[st.pos + 1])))) break;
        if (ch == '#' && st.pos > start && is_space(src[st.pos - 1])) break;
        st.pos++;
    }
    uint raw_end = st.pos;
    while (raw_end > start && is_space(src[raw_end - 1])) raw_end--;
    types::StrRef sr = types::pool_push_bytes(ys, src + start, raw_end - start);
    Token t = {
        .kind = TOK_SCALAR_PLAIN,
        .start = start,
        .len = raw_end - start,
        .indent = tok_indent,
        .line = tok_line,
        .pool_off = sr.off,
        .pool_len = sr.len,
        .has_pool = true,
    };
    return { t, st };
}
