#include "sqli_fold.h"
#include "string.h"

static bool is_unary_op(const SqliToken *t) {
    if (t->type == TOK_OPERATOR) {
        return (t->len == 1 && (t->val[0] == '+' || t->val[0] == '-' || t->val[0] == '!' || t->val[0] == '~'));
    }
    return false;
}

static bool is_value_type(char ty) {
    return ty == TOK_NUMBER || ty == TOK_STRING || ty == TOK_VARIABLE || ty == TOK_BAREWORD;
}

static bool is_not_kw(const SqliToken *t) {
    if (t->type != TOK_LOGIC_OP || t->len != 3) return false;
    char c0 = t->val[0], c1 = t->val[1], c2 = t->val[2];
    if (c0 >= 'a' && c0 <= 'z') c0 -= 32;
    if (c1 >= 'a' && c1 <= 'z') c1 -= 32;
    if (c2 >= 'a' && c2 <= 'z') c2 -= 32;
    return c0 == 'N' && c1 == 'O' && c2 == 'T';
}

static bool fold_step(SqliFolder *f) {
    TokenRing *r = &f->ring;
    if (r->count < 2) return false;

    uint32_t n = r->count;
    SqliToken *last = token_ring_at(r, n - 1u);
    SqliToken *prev = token_ring_at(r, n - 2u);

    /* Fold consecutive comments */
    if (prev->type == TOK_COMMENT && last->type == TOK_COMMENT) {
        r->count--;
        f->folded_events++;
        return true;
    }

    /* Fold unary operator before number/variable/bareword: -1 -> 1 */
    if (is_unary_op(prev) && is_value_type(last->type)) {
        if (n == 2 || token_ring_at(r, n - 3u)->type != TOK_NUMBER) {
            *prev = *last;
            r->count--;
            f->folded_events++;
            return true;
        }
    }

    /* Fold NOT before number/string/variable: NOT 1 -> 1 */
    if (is_not_kw(prev) && is_value_type(last->type)) {
        *prev = *last;
        r->count--;
        f->folded_events++;
        return true;
    }

    if (n >= 3) {
        SqliToken *t0 = token_ring_at(r, n - 3u);

        /* Fold dotted qualified identifier: a.b -> a */
        if ((t0->type == TOK_BAREWORD || t0->type == TOK_VARIABLE) &&
            prev->type == TOK_DOT &&
            (last->type == TOK_BAREWORD || last->type == TOK_NUMBER)) {
            t0->count += 2;
            r->count -= 2;
            f->folded_events++;
            return true;
        }

        /* Fold Postgres cast: val :: type -> val */
        if (is_value_type(t0->type) && prev->type == TOK_OPERATOR &&
            prev->len == 2 && prev->val[0] == ':' && last->type == TOK_SQLTYPE) {
            r->count -= 2;
            f->folded_events++;
            return true;
        }

        /* Fold parenthesized scalar: (1) -> 1 or (s) -> s */
        if (t0->type == TOK_LEFTPARENS && is_value_type(prev->type) && last->type == TOK_RIGHTPARENS) {
            if (n == 3 || token_ring_at(r, n - 4u)->type != TOK_FUNCTION) {
                *t0 = *prev;
                r->count -= 2;
                f->folded_events++;
                return true;
            }
        }

        /* Fold arithmetic/comparison binary op: 1+1 -> 1, 1=1 -> 1, s=s -> s */
        if (is_value_type(t0->type) && prev->type == TOK_OPERATOR && is_value_type(last->type)) {
            if (t0->type == TOK_STRING || last->type == TOK_STRING) {
                t0->type = TOK_STRING;
            } else {
                t0->type = TOK_NUMBER;
            }
            r->count -= 2;
            f->folded_events++;
            return true;
        }

        /* Fold UNION ALL -> UNION */
        if (t0->type == TOK_UNION && prev->type == TOK_KEYWORD && last->type == TOK_EXPRESSION) {
            *prev = *last;
            r->count--;
            f->folded_events++;
            return true;
        }

        /* Fold GROUP BY / ORDER BY -> B */
        if (t0->type == TOK_GROUP && prev->type == TOK_KEYWORD) {
            r->count--;
            f->folded_events++;
            return true;
        }
    }

    return false;
}

void sqli_fold_stream(const char *input, size_t len, SqliDialect dialect, uint32_t flags, SqliFolder *out) {
    memset(out, 0, sizeof(*out));
    token_ring_init(&out->ring);

    SqliLexer lx;
    sqli_lexer_init(&lx, input, len, dialect, flags);

    SqliToken tok;
    char fp[8];
    uint8_t fp_len = 0;

    while (sqli_lexer_next(&lx, &tok)) {
        out->total_tokens++;
        /* Ignore standalone comments unless they appear at the end without prior tokens */
        if (tok.type == TOK_COMMENT && out->ring.count > 0) {
            continue;
        }
        token_ring_push(&out->ring, &tok);
        while (fold_step(out)) {}
    }

    /* Emit up to 5-token structural fingerprint from the ring buffer */
    uint32_t limit = out->ring.count < 5u ? out->ring.count : 5u;
    for (uint32_t i = 0; i < limit; i++) {
        fp[fp_len++] = token_ring_at(&out->ring, i)->type;
    }
    fp[fp_len] = '\0';
    memcpy(out->fingerprint, fp, fp_len + 1u);
    out->fp_len = fp_len;
}
