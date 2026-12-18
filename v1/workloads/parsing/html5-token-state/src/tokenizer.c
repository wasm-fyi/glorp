#include "tokenizer.h"
#include "glorp_shim.h"

static inline bool is_ascii_alpha(uint8_t c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');
}
static inline bool is_ascii_upper(uint8_t c) { return c >= 'A' && c <= 'Z'; }
static inline bool is_ascii_digit(uint8_t c) { return c >= '0' && c <= '9'; }
static inline bool is_ascii_alnum(uint8_t c) { return is_ascii_alpha(c) || is_ascii_digit(c); }
static inline bool is_ascii_hex(uint8_t c) {
    return is_ascii_digit(c) || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
}
static inline bool is_ws(uint8_t c) {
    return c == '\t' || c == '\n' || c == '\f' || c == ' ';
}
static inline uint8_t to_lower(uint8_t c) {
    return is_ascii_upper(c) ? (uint8_t)(c + 32) : c;
}

static void sb_append_ch(StrBuf *sb, char c) {
    if (sb->len + 1 > sb->cap) {
        size_t ncap = sb->cap == 0 ? 256 : sb->cap * 2;
        char *nb = (char *)glorp_realloc(sb->data, ncap);
        if (!nb) return;
        sb->data = nb;
        sb->cap = ncap;
    }
    sb->data[sb->len++] = c;
}

static void sb_append_bytes(StrBuf *sb, const char *s, size_t n) {
    if (n == 0) return;
    if (sb->len + n > sb->cap) {
        size_t ncap = sb->cap == 0 ? 256 : sb->cap * 2;
        while (ncap < sb->len + n) ncap *= 2;
        char *nb = (char *)glorp_realloc(sb->data, ncap);
        if (!nb) return;
        sb->data = nb;
        sb->cap = ncap;
    }
    for (size_t i = 0; i < n; i++) sb->data[sb->len + i] = s[i];
    sb->len += n;
}

static void sb_append_cp(StrBuf *sb, uint32_t cp) {
    char tmp[4];
    size_t n = html5_encode_utf8(cp, tmp);
    sb_append_bytes(sb, tmp, n);
}

static bool sb_ieq_cstr(const StrBuf *sb, size_t off, size_t len, const char *lit) {
    size_t i = 0;
    while (lit[i] != '\0') {
        if (i >= len) return false;
        if (to_lower((uint8_t)sb->data[off + i]) != to_lower((uint8_t)lit[i])) return false;
        i++;
    }
    return i == len;
}

static bool ci_prefix_match(const char *input, size_t pos, size_t len, const char *lit) {
    size_t i = 0;
    while (lit[i] != '\0') {
        if (pos + i >= len) return false;
        if (to_lower((uint8_t)input[pos + i]) != to_lower((uint8_t)lit[i])) return false;
        i++;
    }
    return true;
}

static bool exact_prefix_match(const char *input, size_t pos, size_t len, const char *lit) {
    size_t i = 0;
    while (lit[i] != '\0') {
        if (pos + i >= len) return false;
        if (input[pos + i] != lit[i]) return false;
        i++;
    }
    return true;
}

static void push_token(Html5Tokenizer *tok, Html5Token t) {
    if (tok->token_count + 1 > tok->token_cap) {
        size_t ncap = tok->token_cap == 0 ? 128 : tok->token_cap * 2;
        Html5Token *nt = (Html5Token *)glorp_realloc(tok->tokens, ncap * sizeof(Html5Token));
        if (!nt) return;
        tok->tokens = nt;
        tok->token_cap = ncap;
    }
    tok->tokens[tok->token_count++] = t;
}

static void flush_char_token(Html5Tokenizer *tok, char ch) {
    if (tok->token_count > 0 && tok->tokens[tok->token_count - 1].kind == TOK_CHARACTER) {
        Html5Token *prev = &tok->tokens[tok->token_count - 1];
        if (prev->data_off + prev->data_len == (uint32_t)tok->text_arena.len) {
            sb_append_ch(&tok->text_arena, ch);
            prev->data_len++;
            return;
        }
    }
    Html5Token t = {0};
    t.kind = TOK_CHARACTER;
    t.data_off = (uint32_t)tok->text_arena.len;
    t.data_len = 1;
    sb_append_ch(&tok->text_arena, ch);
    push_token(tok, t);
}

static void flush_char_cp(Html5Tokenizer *tok, uint32_t cp) {
    char buf[4];
    size_t n = html5_encode_utf8(cp, buf);
    for (size_t i = 0; i < n; i++) flush_char_token(tok, buf[i]);
}

static void finish_cur_attr(Html5Tokenizer *tok) {
    if (!tok->has_cur_attr) return;
    tok->has_cur_attr = false;
    /* Check duplicate attribute name within current tag */
    bool dup = false;
    for (uint16_t i = 0; i < tok->cur_tok.attr_count; i++) {
        const Html5Attr *prev = &tok->attrs[tok->cur_tok.attr_start + i];
        if (prev->name_len == tok->cur_attr.name_len) {
            bool same = true;
            for (uint32_t k = 0; k < prev->name_len; k++) {
                if (tok->text_arena.data[prev->name_off + k] !=
                    tok->text_arena.data[tok->cur_attr.name_off + k]) {
                    same = false;
                    break;
                }
            }
            if (same) { dup = true; break; }
        }
    }
    if (dup) {
        tok->parse_errors++;
        return; /* WHATWG drops duplicate attributes */
    }
    if (tok->attr_count + 1 > tok->attr_cap) {
        size_t ncap = tok->attr_cap == 0 ? 128 : tok->attr_cap * 2;
        Html5Attr *na = (Html5Attr *)glorp_realloc(tok->attrs, ncap * sizeof(Html5Attr));
        if (!na) return;
        tok->attrs = na;
        tok->attr_cap = ncap;
    }
    tok->attrs[tok->attr_count++] = tok->cur_attr;
    tok->cur_tok.attr_count++;
}

static void start_new_attr(Html5Tokenizer *tok, char first_ch) {
    finish_cur_attr(tok);
    tok->has_cur_attr = true;
    tok->cur_attr.name_off = (uint32_t)tok->text_arena.len;
    tok->cur_attr.name_len = 1;
    tok->cur_attr.val_off = 0;
    tok->cur_attr.val_len = 0;
    tok->cur_attr.duplicate = false;
    sb_append_ch(&tok->text_arena, first_ch);
}

static void start_attr_value(Html5Tokenizer *tok) {
    if (!tok->has_cur_attr) return;
    tok->cur_attr.val_off = (uint32_t)tok->text_arena.len;
    tok->cur_attr.val_len = 0;
}

static void append_attr_val_ch(Html5Tokenizer *tok, char c) {
    if (!tok->has_cur_attr) return;
    if (tok->cur_attr.val_len == 0) tok->cur_attr.val_off = (uint32_t)tok->text_arena.len;
    sb_append_ch(&tok->text_arena, c);
    tok->cur_attr.val_len++;
}

static void append_attr_val_cp(Html5Tokenizer *tok, uint32_t cp) {
    char buf[4];
    size_t n = html5_encode_utf8(cp, buf);
    for (size_t i = 0; i < n; i++) append_attr_val_ch(tok, buf[i]);
}

static void start_token(Html5Tokenizer *tok, Html5TokenKind kind) {
    tok->cur_tok = (Html5Token){0};
    tok->cur_tok.kind = kind;
    tok->cur_tok.data_off = (uint32_t)tok->text_arena.len;
    tok->cur_tok.attr_start = (uint32_t)tok->attr_count;
    tok->has_cur_tok = true;
    tok->has_cur_attr = false;
}

static inline bool in_attribute_charref(const Html5Tokenizer *tok) {
    return tok->return_state == ST_ATTRIBUTE_VALUE_DOUBLE_QUOTED ||
           tok->return_state == ST_ATTRIBUTE_VALUE_SINGLE_QUOTED ||
           tok->return_state == ST_ATTRIBUTE_VALUE_UNQUOTED;
}

static void emit_cur_token(Html5Tokenizer *tok) {
    if (!tok->has_cur_tok) return;
    finish_cur_attr(tok);
    if (tok->cur_tok.kind == TOK_END_TAG && tok->cur_tok.attr_count > 0) {
        tok->parse_errors++;
    }
    if (tok->cur_tok.kind == TOK_END_TAG && tok->cur_tok.self_closing) {
        tok->parse_errors++;
    }
    push_token(tok, tok->cur_tok);
    tok->has_cur_tok = false;

    /* Tree-builder feedback for RAWTEXT / RCDATA / SCRIPT / PLAINTEXT */
    if (tok->cur_tok.kind == TOK_START_TAG && !tok->cur_tok.self_closing) {
        tok->last_start_tag.len = 0;
        sb_append_bytes(&tok->last_start_tag,
                        tok->text_arena.data + tok->cur_tok.data_off,
                        tok->cur_tok.data_len);
        if (sb_ieq_cstr(&tok->text_arena, tok->cur_tok.data_off, tok->cur_tok.data_len, "script")) {
            tok->state = ST_SCRIPT_DATA;
        } else if (sb_ieq_cstr(&tok->text_arena, tok->cur_tok.data_off, tok->cur_tok.data_len, "textarea") ||
                   sb_ieq_cstr(&tok->text_arena, tok->cur_tok.data_off, tok->cur_tok.data_len, "title")) {
            tok->state = ST_RCDATA;
        } else if (sb_ieq_cstr(&tok->text_arena, tok->cur_tok.data_off, tok->cur_tok.data_len, "style") ||
                   sb_ieq_cstr(&tok->text_arena, tok->cur_tok.data_off, tok->cur_tok.data_len, "xmp") ||
                   sb_ieq_cstr(&tok->text_arena, tok->cur_tok.data_off, tok->cur_tok.data_len, "iframe") ||
                   sb_ieq_cstr(&tok->text_arena, tok->cur_tok.data_off, tok->cur_tok.data_len, "noembed") ||
                   sb_ieq_cstr(&tok->text_arena, tok->cur_tok.data_off, tok->cur_tok.data_len, "noframes")) {
            tok->state = ST_RAWTEXT;
        } else if (sb_ieq_cstr(&tok->text_arena, tok->cur_tok.data_off, tok->cur_tok.data_len, "plaintext")) {
            tok->state = ST_PLAINTEXT;
        }
    }
}

static bool appropriate_end_tag(const Html5Tokenizer *tok) {
    if (tok->last_start_tag.len == 0 || !tok->has_cur_tok || tok->cur_tok.kind != TOK_END_TAG) {
        return false;
    }
    if (tok->cur_tok.data_len != tok->last_start_tag.len) return false;
    for (size_t i = 0; i < tok->last_start_tag.len; i++) {
        if (tok->text_arena.data[tok->cur_tok.data_off + i] != tok->last_start_tag.data[i]) return false;
    }
    return true;
}

static void flush_temp_as_chars(Html5Tokenizer *tok) {
    for (size_t i = 0; i < tok->temp_buf.len; i++) {
        if (in_attribute_charref(tok)) {
            append_attr_val_ch(tok, tok->temp_buf.data[i]);
        } else {
            flush_char_token(tok, tok->temp_buf.data[i]);
        }
    }
}

static inline void set_state(Html5Tokenizer *tok, Html5State s) {
    tok->state = s;
    tok->state_transitions++;
}

void html5_tokenizer_init(Html5Tokenizer *tok, const EntityTrie *entities) {
    *tok = (Html5Tokenizer){0};
    tok->entities = entities;
    tok->state = ST_DATA;
}

void html5_tokenizer_tokenize(Html5Tokenizer *tok, const char *input, size_t len) {
    size_t pos = 0;
    uint32_t guard = 0;
    const uint32_t max_steps = (uint32_t)(len * 8 + 4096);

    while (guard++ < max_steps) {
        bool eof = (pos >= len);
        uint8_t c = eof ? 0 : (uint8_t)input[pos];

        switch (tok->state) {
        case ST_DATA:
            if (eof) {
                Html5Token t = {0};
                t.kind = TOK_EOF;
                push_token(tok, t);
                return;
            }
            if (c == '&') {
                tok->return_state = ST_DATA;
                set_state(tok, ST_CHARACTER_REFERENCE);
                pos++;
            } else if (c == '<') {
                set_state(tok, ST_TAG_OPEN);
                pos++;
            } else if (c == 0) {
                tok->parse_errors++;
                flush_char_cp(tok, 0);
                pos++;
            } else {
                flush_char_token(tok, (char)c);
                pos++;
            }
            break;

        case ST_RCDATA:
            if (eof) {
                Html5Token t = {0};
                t.kind = TOK_EOF;
                push_token(tok, t);
                return;
            }
            if (c == '&') {
                tok->return_state = ST_RCDATA;
                set_state(tok, ST_CHARACTER_REFERENCE);
                pos++;
            } else if (c == '<') {
                set_state(tok, ST_RCDATA_LESS_THAN);
                pos++;
            } else if (c == 0) {
                tok->parse_errors++;
                flush_char_cp(tok, 0xFFFD);
                pos++;
            } else {
                flush_char_token(tok, (char)c);
                pos++;
            }
            break;

        case ST_RAWTEXT:
            if (eof) {
                Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return;
            }
            if (c == '<') {
                set_state(tok, ST_RAWTEXT_LESS_THAN);
                pos++;
            } else if (c == 0) {
                tok->parse_errors++;
                flush_char_cp(tok, 0xFFFD);
                pos++;
            } else {
                flush_char_token(tok, (char)c);
                pos++;
            }
            break;

        case ST_SCRIPT_DATA:
            if (eof) {
                Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return;
            }
            if (c == '<') {
                set_state(tok, ST_SCRIPT_DATA_LESS_THAN);
                pos++;
            } else if (c == 0) {
                tok->parse_errors++;
                flush_char_cp(tok, 0xFFFD);
                pos++;
            } else {
                flush_char_token(tok, (char)c);
                pos++;
            }
            break;

        case ST_PLAINTEXT:
            if (eof) {
                Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return;
            }
            if (c == 0) {
                tok->parse_errors++;
                flush_char_cp(tok, 0xFFFD);
            } else {
                flush_char_token(tok, (char)c);
            }
            pos++;
            break;

        case ST_TAG_OPEN:
            if (eof) {
                tok->parse_errors++;
                flush_char_token(tok, '<');
                Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return;
            }
            if (c == '!') {
                set_state(tok, ST_MARKUP_DECLARATION_OPEN);
                pos++;
            } else if (c == '/') {
                set_state(tok, ST_END_TAG_OPEN);
                pos++;
            } else if (is_ascii_alpha(c)) {
                start_token(tok, TOK_START_TAG);
                set_state(tok, ST_TAG_NAME);
                /* reconsumed */
            } else if (c == '?') {
                tok->parse_errors++;
                start_token(tok, TOK_COMMENT);
                set_state(tok, ST_BOGUS_COMMENT);
                /* reconsumed */
            } else {
                tok->parse_errors++;
                flush_char_token(tok, '<');
                set_state(tok, ST_DATA);
                /* reconsumed */
            }
            break;

        case ST_END_TAG_OPEN:
            if (eof) {
                tok->parse_errors++;
                flush_char_token(tok, '<');
                flush_char_token(tok, '/');
                Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return;
            }
            if (is_ascii_alpha(c)) {
                start_token(tok, TOK_END_TAG);
                set_state(tok, ST_TAG_NAME);
            } else if (c == '>') {
                tok->parse_errors++;
                set_state(tok, ST_DATA);
                pos++;
            } else {
                tok->parse_errors++;
                start_token(tok, TOK_COMMENT);
                set_state(tok, ST_BOGUS_COMMENT);
            }
            break;

        case ST_TAG_NAME:
            if (eof) {
                tok->parse_errors++;
                Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return;
            }
            if (is_ws(c)) {
                set_state(tok, ST_BEFORE_ATTRIBUTE_NAME);
                pos++;
            } else if (c == '/') {
                set_state(tok, ST_SELF_CLOSING_START_TAG);
                pos++;
            } else if (c == '>') {
                set_state(tok, ST_DATA);
                emit_cur_token(tok);
                pos++;
            } else if (c == 0) {
                tok->parse_errors++;
                sb_append_cp(&tok->text_arena, 0xFFFD);
                tok->cur_tok.data_len += 3;
                pos++;
            } else {
                sb_append_ch(&tok->text_arena, (char)to_lower(c));
                tok->cur_tok.data_len++;
                pos++;
            }
            break;

        case ST_RCDATA_LESS_THAN:
            if (!eof && c == '/') {
                tok->temp_buf.len = 0;
                set_state(tok, ST_RCDATA_END_TAG_OPEN);
                pos++;
            } else {
                flush_char_token(tok, '<');
                set_state(tok, ST_RCDATA);
            }
            break;

        case ST_RCDATA_END_TAG_OPEN:
            if (!eof && is_ascii_alpha(c)) {
                start_token(tok, TOK_END_TAG);
                set_state(tok, ST_RCDATA_END_TAG_NAME);
            } else {
                flush_char_token(tok, '<');
                flush_char_token(tok, '/');
                set_state(tok, ST_RCDATA);
            }
            break;

        case ST_RCDATA_END_TAG_NAME:
            if (!eof && is_ws(c) && appropriate_end_tag(tok)) {
                set_state(tok, ST_BEFORE_ATTRIBUTE_NAME);
                pos++;
            } else if (!eof && c == '/' && appropriate_end_tag(tok)) {
                set_state(tok, ST_SELF_CLOSING_START_TAG);
                pos++;
            } else if (!eof && c == '>' && appropriate_end_tag(tok)) {
                set_state(tok, ST_DATA);
                emit_cur_token(tok);
                pos++;
            } else if (!eof && is_ascii_alpha(c)) {
                sb_append_ch(&tok->text_arena, (char)to_lower(c));
                tok->cur_tok.data_len++;
                sb_append_ch(&tok->temp_buf, (char)c);
                pos++;
            } else {
                tok->has_cur_tok = false;
                flush_char_token(tok, '<');
                flush_char_token(tok, '/');
                for (size_t i = 0; i < tok->temp_buf.len; i++) flush_char_token(tok, tok->temp_buf.data[i]);
                set_state(tok, ST_RCDATA);
            }
            break;

        case ST_RAWTEXT_LESS_THAN:
            if (!eof && c == '/') {
                tok->temp_buf.len = 0;
                set_state(tok, ST_RAWTEXT_END_TAG_OPEN);
                pos++;
            } else {
                flush_char_token(tok, '<');
                set_state(tok, ST_RAWTEXT);
            }
            break;

        case ST_RAWTEXT_END_TAG_OPEN:
            if (!eof && is_ascii_alpha(c)) {
                start_token(tok, TOK_END_TAG);
                set_state(tok, ST_RAWTEXT_END_TAG_NAME);
            } else {
                flush_char_token(tok, '<');
                flush_char_token(tok, '/');
                set_state(tok, ST_RAWTEXT);
            }
            break;

        case ST_RAWTEXT_END_TAG_NAME:
            if (!eof && is_ws(c) && appropriate_end_tag(tok)) {
                set_state(tok, ST_BEFORE_ATTRIBUTE_NAME);
                pos++;
            } else if (!eof && c == '/' && appropriate_end_tag(tok)) {
                set_state(tok, ST_SELF_CLOSING_START_TAG);
                pos++;
            } else if (!eof && c == '>' && appropriate_end_tag(tok)) {
                set_state(tok, ST_DATA);
                emit_cur_token(tok);
                pos++;
            } else if (!eof && is_ascii_alpha(c)) {
                sb_append_ch(&tok->text_arena, (char)to_lower(c));
                tok->cur_tok.data_len++;
                sb_append_ch(&tok->temp_buf, (char)c);
                pos++;
            } else {
                tok->has_cur_tok = false;
                flush_char_token(tok, '<');
                flush_char_token(tok, '/');
                for (size_t i = 0; i < tok->temp_buf.len; i++) flush_char_token(tok, tok->temp_buf.data[i]);
                set_state(tok, ST_RAWTEXT);
            }
            break;

        case ST_SCRIPT_DATA_LESS_THAN:
            if (!eof && c == '/') {
                tok->temp_buf.len = 0;
                set_state(tok, ST_SCRIPT_DATA_END_TAG_OPEN);
                pos++;
            } else if (!eof && c == '!') {
                set_state(tok, ST_SCRIPT_DATA_ESCAPE_START);
                flush_char_token(tok, '<');
                flush_char_token(tok, '!');
                pos++;
            } else {
                flush_char_token(tok, '<');
                set_state(tok, ST_SCRIPT_DATA);
            }
            break;

        case ST_SCRIPT_DATA_END_TAG_OPEN:
            if (!eof && is_ascii_alpha(c)) {
                start_token(tok, TOK_END_TAG);
                set_state(tok, ST_SCRIPT_DATA_END_TAG_NAME);
            } else {
                flush_char_token(tok, '<');
                flush_char_token(tok, '/');
                set_state(tok, ST_SCRIPT_DATA);
            }
            break;

        case ST_SCRIPT_DATA_END_TAG_NAME:
            if (!eof && is_ws(c) && appropriate_end_tag(tok)) {
                set_state(tok, ST_BEFORE_ATTRIBUTE_NAME);
                pos++;
            } else if (!eof && c == '/' && appropriate_end_tag(tok)) {
                set_state(tok, ST_SELF_CLOSING_START_TAG);
                pos++;
            } else if (!eof && c == '>' && appropriate_end_tag(tok)) {
                set_state(tok, ST_DATA);
                emit_cur_token(tok);
                pos++;
            } else if (!eof && is_ascii_alpha(c)) {
                sb_append_ch(&tok->text_arena, (char)to_lower(c));
                tok->cur_tok.data_len++;
                sb_append_ch(&tok->temp_buf, (char)c);
                pos++;
            } else {
                tok->has_cur_tok = false;
                flush_char_token(tok, '<');
                flush_char_token(tok, '/');
                for (size_t i = 0; i < tok->temp_buf.len; i++) flush_char_token(tok, tok->temp_buf.data[i]);
                set_state(tok, ST_SCRIPT_DATA);
            }
            break;

        case ST_SCRIPT_DATA_ESCAPE_START:
            if (!eof && c == '-') {
                set_state(tok, ST_SCRIPT_DATA_ESCAPE_START_DASH);
                flush_char_token(tok, '-');
                pos++;
            } else {
                set_state(tok, ST_SCRIPT_DATA);
            }
            break;

        case ST_SCRIPT_DATA_ESCAPE_START_DASH:
            if (!eof && c == '-') {
                set_state(tok, ST_SCRIPT_DATA_ESCAPED_DASH_DASH);
                flush_char_token(tok, '-');
                pos++;
            } else {
                set_state(tok, ST_SCRIPT_DATA);
            }
            break;

        case ST_SCRIPT_DATA_ESCAPED:
            if (eof) {
                tok->parse_errors++;
                Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return;
            }
            if (c == '-') {
                set_state(tok, ST_SCRIPT_DATA_ESCAPED_DASH);
                flush_char_token(tok, '-');
                pos++;
            } else if (c == '<') {
                set_state(tok, ST_SCRIPT_DATA_ESCAPED_LESS_THAN);
                pos++;
            } else if (c == 0) {
                tok->parse_errors++;
                flush_char_cp(tok, 0xFFFD);
                pos++;
            } else {
                flush_char_token(tok, (char)c);
                pos++;
            }
            break;

        case ST_SCRIPT_DATA_ESCAPED_DASH:
            if (eof) {
                tok->parse_errors++;
                Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return;
            }
            if (c == '-') {
                set_state(tok, ST_SCRIPT_DATA_ESCAPED_DASH_DASH);
                flush_char_token(tok, '-');
                pos++;
            } else if (c == '<') {
                set_state(tok, ST_SCRIPT_DATA_ESCAPED_LESS_THAN);
                pos++;
            } else if (c == 0) {
                tok->parse_errors++;
                set_state(tok, ST_SCRIPT_DATA_ESCAPED);
                flush_char_cp(tok, 0xFFFD);
                pos++;
            } else {
                set_state(tok, ST_SCRIPT_DATA_ESCAPED);
                flush_char_token(tok, (char)c);
                pos++;
            }
            break;

        case ST_SCRIPT_DATA_ESCAPED_DASH_DASH:
            if (eof) {
                tok->parse_errors++;
                Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return;
            }
            if (c == '-') {
                flush_char_token(tok, '-');
                pos++;
            } else if (c == '<') {
                set_state(tok, ST_SCRIPT_DATA_ESCAPED_LESS_THAN);
                pos++;
            } else if (c == '>') {
                set_state(tok, ST_SCRIPT_DATA);
                flush_char_token(tok, '>');
                pos++;
            } else if (c == 0) {
                tok->parse_errors++;
                set_state(tok, ST_SCRIPT_DATA_ESCAPED);
                flush_char_cp(tok, 0xFFFD);
                pos++;
            } else {
                set_state(tok, ST_SCRIPT_DATA_ESCAPED);
                flush_char_token(tok, (char)c);
                pos++;
            }
            break;

        case ST_SCRIPT_DATA_ESCAPED_LESS_THAN:
            if (!eof && c == '/') {
                tok->temp_buf.len = 0;
                set_state(tok, ST_SCRIPT_DATA_ESCAPED_END_TAG_OPEN);
                pos++;
            } else if (!eof && is_ascii_alpha(c)) {
                tok->temp_buf.len = 0;
                flush_char_token(tok, '<');
                set_state(tok, ST_SCRIPT_DATA_DOUBLE_ESCAPE_START);
            } else {
                flush_char_token(tok, '<');
                set_state(tok, ST_SCRIPT_DATA_ESCAPED);
            }
            break;

        case ST_SCRIPT_DATA_ESCAPED_END_TAG_OPEN:
            if (!eof && is_ascii_alpha(c)) {
                start_token(tok, TOK_END_TAG);
                set_state(tok, ST_SCRIPT_DATA_ESCAPED_END_TAG_NAME);
            } else {
                flush_char_token(tok, '<');
                flush_char_token(tok, '/');
                set_state(tok, ST_SCRIPT_DATA_ESCAPED);
            }
            break;

        case ST_SCRIPT_DATA_ESCAPED_END_TAG_NAME:
            if (!eof && is_ws(c) && appropriate_end_tag(tok)) {
                set_state(tok, ST_BEFORE_ATTRIBUTE_NAME);
                pos++;
            } else if (!eof && c == '/' && appropriate_end_tag(tok)) {
                set_state(tok, ST_SELF_CLOSING_START_TAG);
                pos++;
            } else if (!eof && c == '>' && appropriate_end_tag(tok)) {
                set_state(tok, ST_DATA);
                emit_cur_token(tok);
                pos++;
            } else if (!eof && is_ascii_alpha(c)) {
                sb_append_ch(&tok->text_arena, (char)to_lower(c));
                tok->cur_tok.data_len++;
                sb_append_ch(&tok->temp_buf, (char)c);
                pos++;
            } else {
                tok->has_cur_tok = false;
                flush_char_token(tok, '<');
                flush_char_token(tok, '/');
                for (size_t i = 0; i < tok->temp_buf.len; i++) flush_char_token(tok, tok->temp_buf.data[i]);
                set_state(tok, ST_SCRIPT_DATA_ESCAPED);
            }
            break;

        case ST_SCRIPT_DATA_DOUBLE_ESCAPE_START:
            if (!eof && (is_ws(c) || c == '/' || c == '>')) {
                if (sb_ieq_cstr(&tok->temp_buf, 0, tok->temp_buf.len, "script")) {
                    set_state(tok, ST_SCRIPT_DATA_DOUBLE_ESCAPED);
                } else {
                    set_state(tok, ST_SCRIPT_DATA_ESCAPED);
                }
                flush_char_token(tok, (char)c);
                pos++;
            } else if (!eof && is_ascii_alpha(c)) {
                sb_append_ch(&tok->temp_buf, (char)to_lower(c));
                flush_char_token(tok, (char)c);
                pos++;
            } else {
                set_state(tok, ST_SCRIPT_DATA_ESCAPED);
            }
            break;

        case ST_SCRIPT_DATA_DOUBLE_ESCAPED:
            if (eof) {
                tok->parse_errors++;
                Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return;
            }
            if (c == '-') {
                set_state(tok, ST_SCRIPT_DATA_DOUBLE_ESCAPED_DASH);
                flush_char_token(tok, '-');
                pos++;
            } else if (c == '<') {
                set_state(tok, ST_SCRIPT_DATA_DOUBLE_ESCAPED_LESS_THAN);
                flush_char_token(tok, '<');
                pos++;
            } else if (c == 0) {
                tok->parse_errors++;
                flush_char_cp(tok, 0xFFFD);
                pos++;
            } else {
                flush_char_token(tok, (char)c);
                pos++;
            }
            break;

        case ST_SCRIPT_DATA_DOUBLE_ESCAPED_DASH:
            if (eof) {
                tok->parse_errors++;
                Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return;
            }
            if (c == '-') {
                set_state(tok, ST_SCRIPT_DATA_DOUBLE_ESCAPED_DASH_DASH);
                flush_char_token(tok, '-');
                pos++;
            } else if (c == '<') {
                set_state(tok, ST_SCRIPT_DATA_DOUBLE_ESCAPED_LESS_THAN);
                flush_char_token(tok, '<');
                pos++;
            } else if (c == 0) {
                tok->parse_errors++;
                set_state(tok, ST_SCRIPT_DATA_DOUBLE_ESCAPED);
                flush_char_cp(tok, 0xFFFD);
                pos++;
            } else {
                set_state(tok, ST_SCRIPT_DATA_DOUBLE_ESCAPED);
                flush_char_token(tok, (char)c);
                pos++;
            }
            break;

        case ST_SCRIPT_DATA_DOUBLE_ESCAPED_DASH_DASH:
            if (eof) {
                tok->parse_errors++;
                Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return;
            }
            if (c == '-') {
                flush_char_token(tok, '-');
                pos++;
            } else if (c == '<') {
                set_state(tok, ST_SCRIPT_DATA_DOUBLE_ESCAPED_LESS_THAN);
                flush_char_token(tok, '<');
                pos++;
            } else if (c == '>') {
                set_state(tok, ST_SCRIPT_DATA);
                flush_char_token(tok, '>');
                pos++;
            } else if (c == 0) {
                tok->parse_errors++;
                set_state(tok, ST_SCRIPT_DATA_DOUBLE_ESCAPED);
                flush_char_cp(tok, 0xFFFD);
                pos++;
            } else {
                set_state(tok, ST_SCRIPT_DATA_DOUBLE_ESCAPED);
                flush_char_token(tok, (char)c);
                pos++;
            }
            break;

        case ST_SCRIPT_DATA_DOUBLE_ESCAPED_LESS_THAN:
            if (!eof && c == '/') {
                tok->temp_buf.len = 0;
                set_state(tok, ST_SCRIPT_DATA_DOUBLE_ESCAPE_END);
                flush_char_token(tok, '/');
                pos++;
            } else {
                set_state(tok, ST_SCRIPT_DATA_DOUBLE_ESCAPED);
            }
            break;

        case ST_SCRIPT_DATA_DOUBLE_ESCAPE_END:
            if (!eof && (is_ws(c) || c == '/' || c == '>')) {
                if (sb_ieq_cstr(&tok->temp_buf, 0, tok->temp_buf.len, "script")) {
                    set_state(tok, ST_SCRIPT_DATA_ESCAPED);
                } else {
                    set_state(tok, ST_SCRIPT_DATA_DOUBLE_ESCAPED);
                }
                flush_char_token(tok, (char)c);
                pos++;
            } else if (!eof && is_ascii_alpha(c)) {
                sb_append_ch(&tok->temp_buf, (char)to_lower(c));
                flush_char_token(tok, (char)c);
                pos++;
            } else {
                set_state(tok, ST_SCRIPT_DATA_DOUBLE_ESCAPED);
            }
            break;

        case ST_BEFORE_ATTRIBUTE_NAME:
            if (eof) {
                set_state(tok, ST_AFTER_ATTRIBUTE_NAME);
            } else if (is_ws(c)) {
                pos++;
            } else if (c == '/' || c == '>') {
                set_state(tok, ST_AFTER_ATTRIBUTE_NAME);
            } else if (c == '=') {
                tok->parse_errors++;
                start_new_attr(tok, '=');
                set_state(tok, ST_ATTRIBUTE_NAME);
                pos++;
            } else {
                start_new_attr(tok, (char)to_lower(c));
                set_state(tok, ST_ATTRIBUTE_NAME);
                pos++;
                /* Handle NUL replacement if c == 0 */
                if (c == 0) {
                    tok->parse_errors++;
                    tok->text_arena.len--; /* replace NUL */
                    sb_append_cp(&tok->text_arena, 0xFFFD);
                    tok->cur_attr.name_len = 3;
                }
            }
            break;

        case ST_ATTRIBUTE_NAME:
            if (eof || is_ws(c) || c == '/' || c == '>') {
                set_state(tok, ST_AFTER_ATTRIBUTE_NAME);
            } else if (c == '=') {
                set_state(tok, ST_BEFORE_ATTRIBUTE_VALUE);
                pos++;
            } else if (c == 0) {
                tok->parse_errors++;
                sb_append_cp(&tok->text_arena, 0xFFFD);
                tok->cur_attr.name_len += 3;
                pos++;
            } else {
                if (c == '"' || c == '\'' || c == '<') tok->parse_errors++;
                sb_append_ch(&tok->text_arena, (char)to_lower(c));
                tok->cur_attr.name_len++;
                pos++;
            }
            break;

        case ST_AFTER_ATTRIBUTE_NAME:
            if (eof) {
                tok->parse_errors++;
                Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return;
            }
            if (is_ws(c)) {
                pos++;
            } else if (c == '/') {
                set_state(tok, ST_SELF_CLOSING_START_TAG);
                pos++;
            } else if (c == '=') {
                set_state(tok, ST_BEFORE_ATTRIBUTE_VALUE);
                pos++;
            } else if (c == '>') {
                set_state(tok, ST_DATA);
                emit_cur_token(tok);
                pos++;
            } else {
                start_new_attr(tok, (char)to_lower(c));
                set_state(tok, ST_ATTRIBUTE_NAME);
                pos++;
            }
            break;

        case ST_BEFORE_ATTRIBUTE_VALUE:
            if (eof) {
                set_state(tok, ST_ATTRIBUTE_VALUE_UNQUOTED);
            } else if (is_ws(c)) {
                pos++;
            } else if (c == '"') {
                start_attr_value(tok);
                set_state(tok, ST_ATTRIBUTE_VALUE_DOUBLE_QUOTED);
                pos++;
            } else if (c == '\'') {
                start_attr_value(tok);
                set_state(tok, ST_ATTRIBUTE_VALUE_SINGLE_QUOTED);
                pos++;
            } else if (c == '>') {
                tok->parse_errors++;
                set_state(tok, ST_DATA);
                emit_cur_token(tok);
                pos++;
            } else {
                start_attr_value(tok);
                set_state(tok, ST_ATTRIBUTE_VALUE_UNQUOTED);
            }
            break;

        case ST_ATTRIBUTE_VALUE_DOUBLE_QUOTED:
            if (eof) {
                tok->parse_errors++;
                Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return;
            }
            if (c == '"') {
                set_state(tok, ST_AFTER_ATTRIBUTE_VALUE_QUOTED);
                pos++;
            } else if (c == '&') {
                tok->return_state = ST_ATTRIBUTE_VALUE_DOUBLE_QUOTED;
                set_state(tok, ST_CHARACTER_REFERENCE);
                pos++;
            } else if (c == 0) {
                tok->parse_errors++;
                append_attr_val_cp(tok, 0xFFFD);
                pos++;
            } else {
                append_attr_val_ch(tok, (char)c);
                pos++;
            }
            break;

        case ST_ATTRIBUTE_VALUE_SINGLE_QUOTED:
            if (eof) {
                tok->parse_errors++;
                Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return;
            }
            if (c == '\'') {
                set_state(tok, ST_AFTER_ATTRIBUTE_VALUE_QUOTED);
                pos++;
            } else if (c == '&') {
                tok->return_state = ST_ATTRIBUTE_VALUE_SINGLE_QUOTED;
                set_state(tok, ST_CHARACTER_REFERENCE);
                pos++;
            } else if (c == 0) {
                tok->parse_errors++;
                append_attr_val_cp(tok, 0xFFFD);
                pos++;
            } else {
                append_attr_val_ch(tok, (char)c);
                pos++;
            }
            break;

        case ST_ATTRIBUTE_VALUE_UNQUOTED:
            if (eof) {
                tok->parse_errors++;
                Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return;
            }
            if (is_ws(c)) {
                set_state(tok, ST_BEFORE_ATTRIBUTE_NAME);
                pos++;
            } else if (c == '&') {
                tok->return_state = ST_ATTRIBUTE_VALUE_UNQUOTED;
                set_state(tok, ST_CHARACTER_REFERENCE);
                pos++;
            } else if (c == '>') {
                set_state(tok, ST_DATA);
                emit_cur_token(tok);
                pos++;
            } else if (c == 0) {
                tok->parse_errors++;
                append_attr_val_cp(tok, 0xFFFD);
                pos++;
            } else {
                if (c == '"' || c == '\'' || c == '<' || c == '=' || c == '`') tok->parse_errors++;
                append_attr_val_ch(tok, (char)c);
                pos++;
            }
            break;

        case ST_AFTER_ATTRIBUTE_VALUE_QUOTED:
            if (eof) {
                tok->parse_errors++;
                Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return;
            }
            if (is_ws(c)) {
                set_state(tok, ST_BEFORE_ATTRIBUTE_NAME);
                pos++;
            } else if (c == '/') {
                set_state(tok, ST_SELF_CLOSING_START_TAG);
                pos++;
            } else if (c == '>') {
                set_state(tok, ST_DATA);
                emit_cur_token(tok);
                pos++;
            } else {
                tok->parse_errors++;
                set_state(tok, ST_BEFORE_ATTRIBUTE_NAME);
            }
            break;

        case ST_SELF_CLOSING_START_TAG:
            if (eof) {
                tok->parse_errors++;
                Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return;
            }
            if (c == '>') {
                tok->cur_tok.self_closing = true;
                set_state(tok, ST_DATA);
                emit_cur_token(tok);
                pos++;
            } else {
                tok->parse_errors++;
                set_state(tok, ST_BEFORE_ATTRIBUTE_NAME);
            }
            break;

        case ST_BOGUS_COMMENT:
            if (eof) {
                emit_cur_token(tok);
                Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return;
            }
            if (c == '>') {
                set_state(tok, ST_DATA);
                emit_cur_token(tok);
                pos++;
            } else if (c == 0) {
                tok->parse_errors++;
                sb_append_cp(&tok->text_arena, 0xFFFD);
                tok->cur_tok.data_len += 3;
                pos++;
            } else {
                sb_append_ch(&tok->text_arena, (char)c);
                tok->cur_tok.data_len++;
                pos++;
            }
            break;

        case ST_MARKUP_DECLARATION_OPEN:
            if (exact_prefix_match(input, pos, len, "--")) {
                pos += 2;
                start_token(tok, TOK_COMMENT);
                set_state(tok, ST_COMMENT_START);
            } else if (ci_prefix_match(input, pos, len, "DOCTYPE")) {
                pos += 7;
                set_state(tok, ST_DOCTYPE);
            } else if (exact_prefix_match(input, pos, len, "[CDATA[")) {
                pos += 7;
                set_state(tok, ST_CDATA_SECTION);
            } else {
                tok->parse_errors++;
                start_token(tok, TOK_COMMENT);
                set_state(tok, ST_BOGUS_COMMENT);
            }
            break;

        case ST_COMMENT_START:
            if (!eof && c == '-') {
                set_state(tok, ST_COMMENT_START_DASH);
                pos++;
            } else if (!eof && c == '>') {
                tok->parse_errors++;
                set_state(tok, ST_DATA);
                emit_cur_token(tok);
                pos++;
            } else {
                set_state(tok, ST_COMMENT);
            }
            break;

        case ST_COMMENT_START_DASH:
            if (eof) {
                tok->parse_errors++;
                emit_cur_token(tok);
                Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return;
            }
            if (c == '-') {
                set_state(tok, ST_COMMENT_END);
                pos++;
            } else if (c == '>') {
                tok->parse_errors++;
                set_state(tok, ST_DATA);
                emit_cur_token(tok);
                pos++;
            } else {
                sb_append_ch(&tok->text_arena, '-');
                tok->cur_tok.data_len++;
                set_state(tok, ST_COMMENT);
            }
            break;

        case ST_COMMENT:
            if (eof) {
                tok->parse_errors++;
                emit_cur_token(tok);
                Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return;
            }
            if (c == '<') {
                sb_append_ch(&tok->text_arena, '<');
                tok->cur_tok.data_len++;
                set_state(tok, ST_COMMENT_LESS_THAN);
                pos++;
            } else if (c == '-') {
                set_state(tok, ST_COMMENT_END_DASH);
                pos++;
            } else if (c == 0) {
                tok->parse_errors++;
                sb_append_cp(&tok->text_arena, 0xFFFD);
                tok->cur_tok.data_len += 3;
                pos++;
            } else {
                sb_append_ch(&tok->text_arena, (char)c);
                tok->cur_tok.data_len++;
                pos++;
            }
            break;

        case ST_COMMENT_LESS_THAN:
            if (!eof && c == '!') {
                sb_append_ch(&tok->text_arena, '!');
                tok->cur_tok.data_len++;
                set_state(tok, ST_COMMENT_LESS_THAN_BANG);
                pos++;
            } else if (!eof && c == '<') {
                sb_append_ch(&tok->text_arena, '<');
                tok->cur_tok.data_len++;
                pos++;
            } else {
                set_state(tok, ST_COMMENT);
            }
            break;

        case ST_COMMENT_LESS_THAN_BANG:
            if (!eof && c == '-') {
                set_state(tok, ST_COMMENT_LESS_THAN_BANG_DASH);
                pos++;
            } else {
                set_state(tok, ST_COMMENT);
            }
            break;

        case ST_COMMENT_LESS_THAN_BANG_DASH:
            if (!eof && c == '-') {
                set_state(tok, ST_COMMENT_LESS_THAN_BANG_DASH_DASH);
                pos++;
            } else {
                set_state(tok, ST_COMMENT_END_DASH);
            }
            break;

        case ST_COMMENT_LESS_THAN_BANG_DASH_DASH:
            if (eof || c == '>') {
                set_state(tok, ST_COMMENT_END);
            } else {
                tok->parse_errors++;
                set_state(tok, ST_COMMENT_END);
            }
            break;

        case ST_COMMENT_END_DASH:
            if (eof) {
                tok->parse_errors++;
                emit_cur_token(tok);
                Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return;
            }
            if (c == '-') {
                set_state(tok, ST_COMMENT_END);
                pos++;
            } else {
                sb_append_ch(&tok->text_arena, '-');
                tok->cur_tok.data_len++;
                set_state(tok, ST_COMMENT);
            }
            break;

        case ST_COMMENT_END:
            if (eof) {
                tok->parse_errors++;
                emit_cur_token(tok);
                Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return;
            }
            if (c == '>') {
                set_state(tok, ST_DATA);
                emit_cur_token(tok);
                pos++;
            } else if (c == '!') {
                set_state(tok, ST_COMMENT_END_BANG);
                pos++;
            } else if (c == '-') {
                sb_append_ch(&tok->text_arena, '-');
                tok->cur_tok.data_len++;
                pos++;
            } else {
                sb_append_bytes(&tok->text_arena, "--", 2);
                tok->cur_tok.data_len += 2;
                set_state(tok, ST_COMMENT);
            }
            break;

        case ST_COMMENT_END_BANG:
            if (eof) {
                tok->parse_errors++;
                emit_cur_token(tok);
                Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return;
            }
            if (c == '-') {
                sb_append_bytes(&tok->text_arena, "--!", 3);
                tok->cur_tok.data_len += 3;
                set_state(tok, ST_COMMENT_END_DASH);
                pos++;
            } else if (c == '>') {
                tok->parse_errors++;
                set_state(tok, ST_DATA);
                emit_cur_token(tok);
                pos++;
            } else {
                sb_append_bytes(&tok->text_arena, "--!", 3);
                tok->cur_tok.data_len += 3;
                set_state(tok, ST_COMMENT);
            }
            break;

        case ST_DOCTYPE:
            if (eof) {
                tok->parse_errors++;
                start_token(tok, TOK_DOCTYPE);
                tok->cur_tok.force_quirks = true;
                emit_cur_token(tok);
                Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return;
            }
            if (is_ws(c)) {
                set_state(tok, ST_BEFORE_DOCTYPE_NAME);
                pos++;
            } else if (c == '>') {
                set_state(tok, ST_BEFORE_DOCTYPE_NAME);
            } else {
                tok->parse_errors++;
                set_state(tok, ST_BEFORE_DOCTYPE_NAME);
            }
            break;

        case ST_BEFORE_DOCTYPE_NAME:
            if (eof) {
                tok->parse_errors++;
                start_token(tok, TOK_DOCTYPE);
                tok->cur_tok.force_quirks = true;
                emit_cur_token(tok);
                Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return;
            }
            if (is_ws(c)) {
                pos++;
            } else if (c == '>') {
                tok->parse_errors++;
                start_token(tok, TOK_DOCTYPE);
                tok->cur_tok.force_quirks = true;
                set_state(tok, ST_DATA);
                emit_cur_token(tok);
                pos++;
            } else {
                start_token(tok, TOK_DOCTYPE);
                sb_append_ch(&tok->text_arena, (char)to_lower(c));
                tok->cur_tok.data_len = 1;
                set_state(tok, ST_DOCTYPE_NAME);
                pos++;
            }
            break;

        case ST_DOCTYPE_NAME:
            if (eof) {
                tok->parse_errors++;
                tok->cur_tok.force_quirks = true;
                emit_cur_token(tok);
                Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return;
            }
            if (is_ws(c)) {
                set_state(tok, ST_AFTER_DOCTYPE_NAME);
                pos++;
            } else if (c == '>') {
                set_state(tok, ST_DATA);
                emit_cur_token(tok);
                pos++;
            } else {
                sb_append_ch(&tok->text_arena, (char)to_lower(c));
                tok->cur_tok.data_len++;
                pos++;
            }
            break;

        case ST_AFTER_DOCTYPE_NAME:
            if (eof) {
                tok->parse_errors++;
                tok->cur_tok.force_quirks = true;
                emit_cur_token(tok);
                Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return;
            }
            if (is_ws(c)) {
                pos++;
            } else if (c == '>') {
                set_state(tok, ST_DATA);
                emit_cur_token(tok);
                pos++;
            } else if (ci_prefix_match(input, pos, len, "PUBLIC")) {
                pos += 6;
                set_state(tok, ST_AFTER_DOCTYPE_PUBLIC_KEYWORD);
            } else if (ci_prefix_match(input, pos, len, "SYSTEM")) {
                pos += 6;
                set_state(tok, ST_AFTER_DOCTYPE_SYSTEM_KEYWORD);
            } else {
                tok->parse_errors++;
                tok->cur_tok.force_quirks = true;
                set_state(tok, ST_BOGUS_DOCTYPE);
            }
            break;

        case ST_AFTER_DOCTYPE_PUBLIC_KEYWORD:
            if (eof) {
                tok->parse_errors++; tok->cur_tok.force_quirks = true; emit_cur_token(tok);
                Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return;
            }
            if (is_ws(c)) { set_state(tok, ST_BEFORE_DOCTYPE_PUBLIC_ID); pos++; }
            else if (c == '"') { tok->parse_errors++; tok->cur_tok.pub_off = (uint32_t)tok->text_arena.len; set_state(tok, ST_DOCTYPE_PUBLIC_ID_DOUBLE_QUOTED); pos++; }
            else if (c == '\'') { tok->parse_errors++; tok->cur_tok.pub_off = (uint32_t)tok->text_arena.len; set_state(tok, ST_DOCTYPE_PUBLIC_ID_SINGLE_QUOTED); pos++; }
            else if (c == '>') { tok->parse_errors++; tok->cur_tok.force_quirks = true; set_state(tok, ST_DATA); emit_cur_token(tok); pos++; }
            else { tok->parse_errors++; tok->cur_tok.force_quirks = true; set_state(tok, ST_BOGUS_DOCTYPE); }
            break;

        case ST_BEFORE_DOCTYPE_PUBLIC_ID:
            if (eof) {
                tok->parse_errors++; tok->cur_tok.force_quirks = true; emit_cur_token(tok);
                Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return;
            }
            if (is_ws(c)) { pos++; }
            else if (c == '"') { tok->cur_tok.pub_off = (uint32_t)tok->text_arena.len; set_state(tok, ST_DOCTYPE_PUBLIC_ID_DOUBLE_QUOTED); pos++; }
            else if (c == '\'') { tok->cur_tok.pub_off = (uint32_t)tok->text_arena.len; set_state(tok, ST_DOCTYPE_PUBLIC_ID_SINGLE_QUOTED); pos++; }
            else if (c == '>') { tok->parse_errors++; tok->cur_tok.force_quirks = true; set_state(tok, ST_DATA); emit_cur_token(tok); pos++; }
            else { tok->parse_errors++; tok->cur_tok.force_quirks = true; set_state(tok, ST_BOGUS_DOCTYPE); }
            break;

        case ST_DOCTYPE_PUBLIC_ID_DOUBLE_QUOTED:
            if (eof) { tok->parse_errors++; tok->cur_tok.force_quirks = true; emit_cur_token(tok); Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return; }
            if (c == '"') { set_state(tok, ST_AFTER_DOCTYPE_PUBLIC_ID); pos++; }
            else if (c == '>') { tok->parse_errors++; tok->cur_tok.force_quirks = true; set_state(tok, ST_DATA); emit_cur_token(tok); pos++; }
            else { sb_append_ch(&tok->text_arena, (char)c); tok->cur_tok.pub_len++; pos++; }
            break;

        case ST_DOCTYPE_PUBLIC_ID_SINGLE_QUOTED:
            if (eof) { tok->parse_errors++; tok->cur_tok.force_quirks = true; emit_cur_token(tok); Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return; }
            if (c == '\'') { set_state(tok, ST_AFTER_DOCTYPE_PUBLIC_ID); pos++; }
            else if (c == '>') { tok->parse_errors++; tok->cur_tok.force_quirks = true; set_state(tok, ST_DATA); emit_cur_token(tok); pos++; }
            else { sb_append_ch(&tok->text_arena, (char)c); tok->cur_tok.pub_len++; pos++; }
            break;

        case ST_AFTER_DOCTYPE_PUBLIC_ID:
            if (eof) { tok->parse_errors++; tok->cur_tok.force_quirks = true; emit_cur_token(tok); Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return; }
            if (is_ws(c)) { set_state(tok, ST_BETWEEN_DOCTYPE_PUBLIC_AND_SYSTEM_IDS); pos++; }
            else if (c == '>') { set_state(tok, ST_DATA); emit_cur_token(tok); pos++; }
            else if (c == '"') { tok->parse_errors++; tok->cur_tok.sys_off = (uint32_t)tok->text_arena.len; set_state(tok, ST_DOCTYPE_SYSTEM_ID_DOUBLE_QUOTED); pos++; }
            else if (c == '\'') { tok->parse_errors++; tok->cur_tok.sys_off = (uint32_t)tok->text_arena.len; set_state(tok, ST_DOCTYPE_SYSTEM_ID_SINGLE_QUOTED); pos++; }
            else { tok->parse_errors++; tok->cur_tok.force_quirks = true; set_state(tok, ST_BOGUS_DOCTYPE); }
            break;

        case ST_BETWEEN_DOCTYPE_PUBLIC_AND_SYSTEM_IDS:
            if (eof) { tok->parse_errors++; tok->cur_tok.force_quirks = true; emit_cur_token(tok); Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return; }
            if (is_ws(c)) { pos++; }
            else if (c == '>') { set_state(tok, ST_DATA); emit_cur_token(tok); pos++; }
            else if (c == '"') { tok->cur_tok.sys_off = (uint32_t)tok->text_arena.len; set_state(tok, ST_DOCTYPE_SYSTEM_ID_DOUBLE_QUOTED); pos++; }
            else if (c == '\'') { tok->cur_tok.sys_off = (uint32_t)tok->text_arena.len; set_state(tok, ST_DOCTYPE_SYSTEM_ID_SINGLE_QUOTED); pos++; }
            else { tok->parse_errors++; tok->cur_tok.force_quirks = true; set_state(tok, ST_BOGUS_DOCTYPE); }
            break;

        case ST_AFTER_DOCTYPE_SYSTEM_KEYWORD:
            if (eof) { tok->parse_errors++; tok->cur_tok.force_quirks = true; emit_cur_token(tok); Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return; }
            if (is_ws(c)) { set_state(tok, ST_BEFORE_DOCTYPE_SYSTEM_ID); pos++; }
            else if (c == '"') { tok->parse_errors++; tok->cur_tok.sys_off = (uint32_t)tok->text_arena.len; set_state(tok, ST_DOCTYPE_SYSTEM_ID_DOUBLE_QUOTED); pos++; }
            else if (c == '\'') { tok->parse_errors++; tok->cur_tok.sys_off = (uint32_t)tok->text_arena.len; set_state(tok, ST_DOCTYPE_SYSTEM_ID_SINGLE_QUOTED); pos++; }
            else if (c == '>') { tok->parse_errors++; tok->cur_tok.force_quirks = true; set_state(tok, ST_DATA); emit_cur_token(tok); pos++; }
            else { tok->parse_errors++; tok->cur_tok.force_quirks = true; set_state(tok, ST_BOGUS_DOCTYPE); }
            break;

        case ST_BEFORE_DOCTYPE_SYSTEM_ID:
            if (eof) { tok->parse_errors++; tok->cur_tok.force_quirks = true; emit_cur_token(tok); Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return; }
            if (is_ws(c)) { pos++; }
            else if (c == '"') { tok->cur_tok.sys_off = (uint32_t)tok->text_arena.len; set_state(tok, ST_DOCTYPE_SYSTEM_ID_DOUBLE_QUOTED); pos++; }
            else if (c == '\'') { tok->cur_tok.sys_off = (uint32_t)tok->text_arena.len; set_state(tok, ST_DOCTYPE_SYSTEM_ID_SINGLE_QUOTED); pos++; }
            else if (c == '>') { tok->parse_errors++; tok->cur_tok.force_quirks = true; set_state(tok, ST_DATA); emit_cur_token(tok); pos++; }
            else { tok->parse_errors++; tok->cur_tok.force_quirks = true; set_state(tok, ST_BOGUS_DOCTYPE); }
            break;

        case ST_DOCTYPE_SYSTEM_ID_DOUBLE_QUOTED:
            if (eof) { tok->parse_errors++; tok->cur_tok.force_quirks = true; emit_cur_token(tok); Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return; }
            if (c == '"') { set_state(tok, ST_AFTER_DOCTYPE_SYSTEM_ID); pos++; }
            else if (c == '>') { tok->parse_errors++; tok->cur_tok.force_quirks = true; set_state(tok, ST_DATA); emit_cur_token(tok); pos++; }
            else { sb_append_ch(&tok->text_arena, (char)c); tok->cur_tok.sys_len++; pos++; }
            break;

        case ST_DOCTYPE_SYSTEM_ID_SINGLE_QUOTED:
            if (eof) { tok->parse_errors++; tok->cur_tok.force_quirks = true; emit_cur_token(tok); Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return; }
            if (c == '\'') { set_state(tok, ST_AFTER_DOCTYPE_SYSTEM_ID); pos++; }
            else if (c == '>') { tok->parse_errors++; tok->cur_tok.force_quirks = true; set_state(tok, ST_DATA); emit_cur_token(tok); pos++; }
            else { sb_append_ch(&tok->text_arena, (char)c); tok->cur_tok.sys_len++; pos++; }
            break;

        case ST_AFTER_DOCTYPE_SYSTEM_ID:
            if (eof) { tok->parse_errors++; tok->cur_tok.force_quirks = true; emit_cur_token(tok); Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return; }
            if (is_ws(c)) { pos++; }
            else if (c == '>') { set_state(tok, ST_DATA); emit_cur_token(tok); pos++; }
            else { tok->parse_errors++; set_state(tok, ST_BOGUS_DOCTYPE); }
            break;

        case ST_BOGUS_DOCTYPE:
            if (eof) { emit_cur_token(tok); Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return; }
            if (c == '>') { set_state(tok, ST_DATA); emit_cur_token(tok); pos++; }
            else { pos++; }
            break;

        case ST_CDATA_SECTION:
            if (eof) { tok->parse_errors++; Html5Token t = {0}; t.kind = TOK_EOF; push_token(tok, t); return; }
            if (c == ']') { set_state(tok, ST_CDATA_SECTION_BRACKET); pos++; }
            else { flush_char_token(tok, (char)c); pos++; }
            break;

        case ST_CDATA_SECTION_BRACKET:
            if (!eof && c == ']') { set_state(tok, ST_CDATA_SECTION_END); pos++; }
            else { flush_char_token(tok, ']'); set_state(tok, ST_CDATA_SECTION); }
            break;

        case ST_CDATA_SECTION_END:
            if (!eof && c == ']') { flush_char_token(tok, ']'); pos++; }
            else if (!eof && c == '>') { set_state(tok, ST_DATA); pos++; }
            else { flush_char_token(tok, ']'); flush_char_token(tok, ']'); set_state(tok, ST_CDATA_SECTION); }
            break;

        case ST_CHARACTER_REFERENCE:
            tok->temp_buf.len = 0;
            sb_append_ch(&tok->temp_buf, '&');
            if (!eof && is_ascii_alnum(c)) {
                set_state(tok, ST_NAMED_CHARACTER_REFERENCE);
            } else if (!eof && c == '#') {
                sb_append_ch(&tok->temp_buf, '#');
                set_state(tok, ST_NUMERIC_CHARACTER_REFERENCE);
                pos++;
            } else {
                flush_temp_as_chars(tok);
                set_state(tok, tok->return_state);
            }
            break;

        case ST_NAMED_CHARACTER_REFERENCE: {
            size_t mlen = 0;
            int32_t eidx = html5_entity_trie_match(tok->entities, input + pos, len - pos, &mlen);
            if (eidx >= 0) {
                const HtmlEntityDef *ed = html5_entity_get(eidx);
                sb_append_bytes(&tok->temp_buf, input + pos, mlen);
                pos += mlen;
                bool ends_semi = (tok->temp_buf.len > 0 && tok->temp_buf.data[tok->temp_buf.len - 1] == ';');
                uint8_t next_ch = (pos < len) ? (uint8_t)input[pos] : 0;
                if (in_attribute_charref(tok) && !ends_semi &&
                    (next_ch == '=' || is_ascii_alnum(next_ch))) {
                    flush_temp_as_chars(tok);
                    set_state(tok, tok->return_state);
                } else {
                    if (!ends_semi) tok->parse_errors++;
                    if (in_attribute_charref(tok)) {
                        append_attr_val_cp(tok, ed->cp1);
                        if (ed->cp2) append_attr_val_cp(tok, ed->cp2);
                    } else {
                        flush_char_cp(tok, ed->cp1);
                        if (ed->cp2) flush_char_cp(tok, ed->cp2);
                    }
                    set_state(tok, tok->return_state);
                }
            } else {
                flush_temp_as_chars(tok);
                set_state(tok, ST_AMBIGUOUS_AMPERSAND);
            }
            break;
        }

        case ST_AMBIGUOUS_AMPERSAND:
            if (!eof && is_ascii_alnum(c)) {
                if (in_attribute_charref(tok)) append_attr_val_ch(tok, (char)c);
                else flush_char_token(tok, (char)c);
                pos++;
            } else {
                if (!eof && c == ';') tok->parse_errors++;
                set_state(tok, tok->return_state);
            }
            break;

        case ST_NUMERIC_CHARACTER_REFERENCE:
            tok->charref_code = 0;
            if (!eof && (c == 'x' || c == 'X')) {
                sb_append_ch(&tok->temp_buf, (char)c);
                set_state(tok, ST_HEX_CHARACTER_REFERENCE_START);
                pos++;
            } else {
                set_state(tok, ST_DEC_CHARACTER_REFERENCE_START);
            }
            break;

        case ST_HEX_CHARACTER_REFERENCE_START:
            if (!eof && is_ascii_hex(c)) {
                set_state(tok, ST_HEX_CHARACTER_REFERENCE);
            } else {
                tok->parse_errors++;
                flush_temp_as_chars(tok);
                set_state(tok, tok->return_state);
            }
            break;

        case ST_DEC_CHARACTER_REFERENCE_START:
            if (!eof && is_ascii_digit(c)) {
                set_state(tok, ST_DEC_CHARACTER_REFERENCE);
            } else {
                tok->parse_errors++;
                flush_temp_as_chars(tok);
                set_state(tok, tok->return_state);
            }
            break;

        case ST_HEX_CHARACTER_REFERENCE:
            if (!eof && is_ascii_digit(c)) {
                if (tok->charref_code <= 0x110000) tok->charref_code = tok->charref_code * 16 + (uint32_t)(c - '0');
                pos++;
            } else if (!eof && c >= 'A' && c <= 'F') {
                if (tok->charref_code <= 0x110000) tok->charref_code = tok->charref_code * 16 + (uint32_t)(c - 'A' + 10);
                pos++;
            } else if (!eof && c >= 'a' && c <= 'f') {
                if (tok->charref_code <= 0x110000) tok->charref_code = tok->charref_code * 16 + (uint32_t)(c - 'a' + 10);
                pos++;
            } else if (!eof && c == ';') {
                set_state(tok, ST_NUMERIC_CHARACTER_REFERENCE_END);
                pos++;
            } else {
                tok->parse_errors++;
                set_state(tok, ST_NUMERIC_CHARACTER_REFERENCE_END);
            }
            break;

        case ST_DEC_CHARACTER_REFERENCE:
            if (!eof && is_ascii_digit(c)) {
                if (tok->charref_code <= 0x110000) tok->charref_code = tok->charref_code * 10 + (uint32_t)(c - '0');
                pos++;
            } else if (!eof && c == ';') {
                set_state(tok, ST_NUMERIC_CHARACTER_REFERENCE_END);
                pos++;
            } else {
                tok->parse_errors++;
                set_state(tok, ST_NUMERIC_CHARACTER_REFERENCE_END);
            }
            break;

        case ST_NUMERIC_CHARACTER_REFERENCE_END: {
            bool err = false;
            uint32_t fixed = html5_numeric_charref_fixup(tok->charref_code, &err);
            if (err) tok->parse_errors++;
            if (in_attribute_charref(tok)) {
                append_attr_val_cp(tok, fixed);
            } else {
                flush_char_cp(tok, fixed);
            }
            set_state(tok, tok->return_state);
            break;
        }
        }
    }
}

uint64_t html5_tokenizer_checksum(const Html5Tokenizer *tok, uint64_t seed) {
    uint64_t h = seed;
    h = glorp_fnv1a64_u64(h, tok->token_count);
    h = glorp_fnv1a64_u64(h, tok->attr_count);
    h = glorp_fnv1a64_u64(h, tok->parse_errors);
    h = glorp_fnv1a64_u64(h, tok->state_transitions);
    for (size_t i = 0; i < tok->token_count; i++) {
        const Html5Token *t = &tok->tokens[i];
        h = glorp_fnv1a64_u64(h, (uint64_t)t->kind);
        h = glorp_fnv1a64_u64(h, t->self_closing ? 1u : 0u);
        h = glorp_fnv1a64_u64(h, t->force_quirks ? 1u : 0u);
        if (t->data_len > 0) {
            h = glorp_fnv1a64_bytes(h, tok->text_arena.data + t->data_off, t->data_len);
        }
        for (uint16_t a = 0; a < t->attr_count; a++) {
            const Html5Attr *at = &tok->attrs[t->attr_start + a];
            h = glorp_fnv1a64_bytes(h, tok->text_arena.data + at->name_off, at->name_len);
            if (at->val_len > 0) {
                h = glorp_fnv1a64_bytes(h, tok->text_arena.data + at->val_off, at->val_len);
            }
        }
    }
    return h;
}
