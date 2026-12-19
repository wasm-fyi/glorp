#include "pratt_parser.hpp"

namespace py312 {

using NudFn = AstNode *(*)(PrattParser *, const Token &);
using LedFn = AstNode *(*)(PrattParser *, AstNode *, const Token &, int);

static AstNode *nud_atom(PrattParser *p, const Token &t) {
    NodeKind nk = NodeKind::NAME_EXPR;
    if (t.kind == TokKind::NUMBER) nk = NodeKind::NUMBER_EXPR;
    else if (t.kind == TokKind::STRING) nk = NodeKind::STRING_EXPR;
    AstNode *n = p->make_node(nk);
    n->op = t.kind;
    n->text = t.text;
    n->num_val = t.num_val;
    n->is_float = t.is_float;
    return n;
}

static AstNode *nud_unary(PrattParser *p, const Token &t) {
    int rbp = (t.kind == TokKind::KW_NOT) ? 35 : 95;
    AstNode *n = p->make_node(NodeKind::UNARY_EXPR);
    n->op = t.kind;
    n->left = p->parse_expr(rbp);
    return n;
}

static AstNode *nud_paren(PrattParser *p, const Token &) {
    if (p->match(TokKind::RPAR)) {
        return p->make_node(NodeKind::TUPLE_EXPR);
    }
    AstNode *first = p->parse_expr(0);
    if (p->match(TokKind::COMMA)) {
        AstNode *arr[32];
        uint32_t c = 0;
        arr[c++] = first;
        while (p->peek().kind != TokKind::RPAR && p->peek().kind != TokKind::EOF_TOK) {
            if (c < 32) arr[c++] = p->parse_expr(0);
            else p->parse_expr(0);
            if (!p->match(TokKind::COMMA)) break;
        }
        p->expect(TokKind::RPAR);
        AstNode *tup = p->make_node(NodeKind::TUPLE_EXPR);
        tup->item_count = c;
        tup->items = p->make_node(NodeKind::TUPLE_EXPR) ? nullptr : nullptr;
        tup->left = arr[0];
        tup->right = (c > 1) ? arr[c - 1] : nullptr;
        return tup;
    }
    p->expect(TokKind::RPAR);
    return first;
}

static AstNode *nud_list(PrattParser *p, const Token &) {
    AstNode *lst = p->make_node(NodeKind::LIST_EXPR);
    AstNode *tmp[32];
    uint32_t c = 0;
    while (p->peek().kind != TokKind::RSQB && p->peek().kind != TokKind::EOF_TOK) {
        AstNode *elem = p->parse_expr(0);
        if (c < 32) tmp[c++] = elem;
        if (p->peek().kind == TokKind::KW_FOR) {
            p->advance();
            AstNode *target = p->parse_expr(45);
            p->expect(TokKind::KW_IN);
            AstNode *iter = p->parse_expr(20);
            AstNode *comp = p->make_node(NodeKind::FOR_STMT);
            comp->left = target;
            comp->right = iter;
            comp->extra = elem;
            if (p->match(TokKind::KW_IF)) {
                comp->items = nullptr;
                comp->op = TokKind::KW_IF;
                (void)p->parse_expr(20);
            }
            lst->extra = comp;
            break;
        }
        if (!p->match(TokKind::COMMA)) break;
    }
    p->expect(TokKind::RSQB);
    lst->item_count = c;
    if (c > 0) lst->left = tmp[0];
    return lst;
}

static AstNode *nud_dict(PrattParser *p, const Token &) {
    AstNode *d = p->make_node(NodeKind::DICT_EXPR);
    uint32_t c = 0;
    while (p->peek().kind != TokKind::RBRACE && p->peek().kind != TokKind::EOF_TOK) {
        AstNode *k = p->parse_expr(0);
        if (p->match(TokKind::COLON)) {
            AstNode *v = p->parse_expr(0);
            d->left = k;
            d->right = v;
        } else {
            d->left = k;
        }
        ++c;
        if (!p->match(TokKind::COMMA)) break;
    }
    p->expect(TokKind::RBRACE);
    d->item_count = c;
    return d;
}

static AstNode *nud_lambda(PrattParser *p, const Token &) {
    AstNode *lam = p->make_node(NodeKind::LAMBDA_EXPR);
    uint32_t pcnt = 0;
    while (p->peek().kind != TokKind::COLON && p->peek().kind != TokKind::EOF_TOK) {
        p->advance();
        ++pcnt;
        if (!p->match(TokKind::COMMA)) break;
    }
    p->expect(TokKind::COLON);
    lam->item_count = pcnt;
    lam->left = p->parse_expr(0);
    return lam;
}

static AstNode *led_binary(PrattParser *p, AstNode *lhs, const Token &t, int rbp) {
    AstNode *n = p->make_node(NodeKind::BINARY_EXPR);
    n->op = t.kind;
    n->left = lhs;
    n->right = p->parse_expr(rbp);
    return n;
}

static AstNode *led_walrus(PrattParser *p, AstNode *lhs, const Token &t, int rbp) {
    AstNode *n = p->make_node(NodeKind::WALRUS_EXPR);
    n->op = t.kind;
    n->left = lhs;
    n->right = p->parse_expr(rbp);
    return n;
}

static AstNode *led_ternary(PrattParser *p, AstNode *lhs, const Token &, int) {
    AstNode *n = p->make_node(NodeKind::TERNARY_EXPR);
    n->left = lhs;
    n->extra = p->parse_expr(0);
    p->expect(TokKind::KW_ELSE);
    n->right = p->parse_expr(10);
    return n;
}

static AstNode *led_call(PrattParser *p, AstNode *lhs, const Token &, int) {
    AstNode *call = p->make_node(NodeKind::CALL_EXPR);
    call->left = lhs;
    uint32_t argc = 0;
    AstNode *last = nullptr;
    while (p->peek().kind != TokKind::RPAR && p->peek().kind != TokKind::EOF_TOK) {
        if (p->peek().kind == TokKind::STAR || p->peek().kind == TokKind::DOUBLESTAR) {
            p->advance();
        }
        AstNode *a = p->parse_expr(0);
        if (p->match(TokKind::ASSIGN)) {
            AstNode *kw = p->make_node(NodeKind::ASSIGN_STMT);
            kw->left = a;
            kw->right = p->parse_expr(0);
            last = kw;
        } else {
            last = a;
        }
        ++argc;
        if (!p->match(TokKind::COMMA)) break;
    }
    p->expect(TokKind::RPAR);
    call->item_count = argc;
    call->right = last;
    return call;
}

static AstNode *led_attr(PrattParser *p, AstNode *lhs, const Token &, int) {
    AstNode *a = p->make_node(NodeKind::ATTR_EXPR);
    a->left = lhs;
    if (p->peek().kind == TokKind::NAME) {
        a->text = p->peek().text;
        p->advance();
    }
    return a;
}

static AstNode *led_subscript(PrattParser *p, AstNode *lhs, const Token &, int) {
    AstNode *sub = p->make_node(NodeKind::SUBSCRIPT_EXPR);
    sub->left = lhs;
    if (p->peek().kind != TokKind::COLON && p->peek().kind != TokKind::RSQB) {
        sub->right = p->parse_expr(0);
    }
    if (p->match(TokKind::COLON)) {
        if (p->peek().kind != TokKind::COLON && p->peek().kind != TokKind::RSQB) {
            sub->extra = p->parse_expr(0);
        }
        if (p->match(TokKind::COLON) && p->peek().kind != TokKind::RSQB) {
            (void)p->parse_expr(0);
        }
    }
    p->expect(TokKind::RSQB);
    return sub;
}

struct InfixRule {
    int lbp;
    int rbp;
    LedFn fn;
};

static InfixRule get_infix_rule(TokKind k) {
    switch (k) {
        case TokKind::WALRUS:      return {5, 5, led_walrus};
        case TokKind::KW_IF:       return {12, 12, led_ternary};
        case TokKind::KW_OR:       return {20, 21, led_binary};
        case TokKind::KW_AND:      return {30, 31, led_binary};
        case TokKind::EQEQUAL:
        case TokKind::NOTEQUAL:
        case TokKind::LESS:
        case TokKind::LESSEQUAL:
        case TokKind::GREATER:
        case TokKind::GREATEREQUAL:
        case TokKind::KW_IN:
        case TokKind::KW_IS:       return {40, 41, led_binary};
        case TokKind::VBAR:        return {50, 51, led_binary};
        case TokKind::CIRCUMFLEX:  return {55, 56, led_binary};
        case TokKind::AMPER:       return {60, 61, led_binary};
        case TokKind::LSHIFT:
        case TokKind::RSHIFT:      return {65, 66, led_binary};
        case TokKind::PLUS:
        case TokKind::MINUS:       return {70, 71, led_binary};
        case TokKind::STAR:
        case TokKind::AT:
        case TokKind::SLASH:
        case TokKind::DOUBLESLASH:
        case TokKind::PERCENT:     return {80, 81, led_binary};
        case TokKind::DOUBLESTAR:  return {100, 99, led_binary}; // right-associative
        case TokKind::LPAR:        return {110, 110, led_call};
        case TokKind::DOT:         return {110, 110, led_attr};
        case TokKind::LSQB:        return {110, 110, led_subscript};
        default:                   return {0, 0, nullptr};
    }
}

static NudFn get_prefix_rule(TokKind k) {
    switch (k) {
        case TokKind::NAME:
        case TokKind::NUMBER:
        case TokKind::STRING:
        case TokKind::KW_TRUE:
        case TokKind::KW_FALSE:
        case TokKind::KW_NONE:
        case TokKind::ELLIPSIS:
            return nud_atom;
        case TokKind::PLUS:
        case TokKind::MINUS:
        case TokKind::TILDE:
        case TokKind::KW_NOT:
        case TokKind::KW_AWAIT:
            return nud_unary;
        case TokKind::LPAR:   return nud_paren;
        case TokKind::LSQB:   return nud_list;
        case TokKind::LBRACE: return nud_dict;
        case TokKind::KW_LAMBDA: return nud_lambda;
        default: return nullptr;
    }
}

PrattParser::PrattParser(const Token *toks, uint32_t count, AstArena *arena)
    : toks_(toks), count_(count), pos_(0), arena_(arena) {}

const Token &PrattParser::advance() {
    const Token &cur = toks_[pos_];
    if (pos_ + 1 < count_) ++pos_;
    return cur;
}

bool PrattParser::match(TokKind k) {
    if (peek().kind == k) {
        advance();
        return true;
    }
    return false;
}

bool PrattParser::expect(TokKind k) {
    if (peek().kind == k) {
        advance();
        return true;
    }
    ++errors_;
    return false;
}

AstNode *PrattParser::make_node(NodeKind k) {
    ++nodes_;
    AstNode *n = arena_->alloc_node();
    n->kind = k;
    return n;
}

AstNode *PrattParser::parse_fstring() {
    advance(); // FSTRING_START
    AstNode *fs = make_node(NodeKind::FSTRING_EXPR);
    AstNode *tmp[32];
    uint32_t c = 0;
    while (peek().kind != TokKind::FSTRING_END && peek().kind != TokKind::EOF_TOK) {
        if (peek().kind == TokKind::FSTRING_MIDDLE) {
            AstNode *mid = make_node(NodeKind::STRING_EXPR);
            mid->text = peek().text;
            advance();
            if (c < 32) tmp[c++] = mid;
        } else if (match(TokKind::LBRACE)) {
            AstNode *expr = parse_expr(0);
            if (match(TokKind::ASSIGN)) {
                // PEP 701 debug specifier f"{x=}"
            }
            if (match(TokKind::BANG) && peek().kind == TokKind::NAME) {
                advance();
            }
            if (match(TokKind::COLON)) {
                while (peek().kind != TokKind::RBRACE && peek().kind != TokKind::EOF_TOK) {
                    if (peek().kind == TokKind::FSTRING_MIDDLE) {
                        advance();
                    } else if (match(TokKind::LBRACE)) {
                        AstNode *nested = parse_expr(0);
                        if (c < 32) tmp[c++] = nested;
                        expect(TokKind::RBRACE);
                    } else {
                        advance();
                    }
                }
            }
            expect(TokKind::RBRACE);
            if (c < 32) tmp[c++] = expr;
        } else {
            advance();
        }
    }
    match(TokKind::FSTRING_END);
    fs->item_count = c;
    fs->items = arena_->alloc_ptrs(c);
    for (uint32_t i = 0; i < c; ++i) fs->items[i] = tmp[i];
    return fs;
}

AstNode *PrattParser::parse_expr(int min_bp) {
    if (peek().kind == TokKind::FSTRING_START) {
        AstNode *lhs = parse_fstring();
        while (true) {
            InfixRule r = get_infix_rule(peek().kind);
            if (r.fn == nullptr || r.lbp < min_bp) break;
            Token op = advance();
            lhs = r.fn(this, lhs, op, r.rbp);
        }
        return lhs;
    }

    NudFn nud = get_prefix_rule(peek().kind);
    if (nud == nullptr) {
        ++errors_;
        advance();
        return make_node(NodeKind::NAME_EXPR);
    }
    Token first = advance();
    AstNode *lhs = nud(this, first);

    while (true) {
        // Handle `not in` and `is not`
        InfixRule r = get_infix_rule(peek().kind);
        if (r.fn == nullptr || r.lbp < min_bp) break;
        Token op = advance();
        if (op.kind == TokKind::KW_IS && peek().kind == TokKind::KW_NOT) advance();
        lhs = r.fn(this, lhs, op, r.rbp);
    }
    return lhs;
}

AstNode *PrattParser::parse_block() {
    AstNode *blk = make_node(NodeKind::BLOCK);
    while (match(TokKind::NEWLINE)) {}
    if (!match(TokKind::INDENT)) {
        // Single-line suite
        blk->item_count = 1;
        blk->items = arena_->alloc_ptrs(1);
        blk->items[0] = parse_stmt();
        return blk;
    }
    AstNode *tmp[128];
    uint32_t c = 0;
    while (peek().kind != TokKind::DEDENT && peek().kind != TokKind::EOF_TOK) {
        if (match(TokKind::NEWLINE)) continue;
        AstNode *st = parse_stmt();
        if (c < 128) tmp[c++] = st;
    }
    expect(TokKind::DEDENT);
    blk->item_count = c;
    blk->items = arena_->alloc_ptrs(c);
    for (uint32_t i = 0; i < c; ++i) blk->items[i] = tmp[i];
    return blk;
}

AstNode *PrattParser::parse_if() {
    advance(); // if/elif
    AstNode *n = make_node(NodeKind::IF_STMT);
    n->left = parse_expr(0);
    expect(TokKind::COLON);
    n->right = parse_block();
    if (peek().kind == TokKind::KW_ELIF) {
        n->extra = parse_if();
    } else if (match(TokKind::KW_ELSE)) {
        expect(TokKind::COLON);
        n->extra = parse_block();
    }
    return n;
}

AstNode *PrattParser::parse_def(bool) {
    advance(); // def
    AstNode *fn = make_node(NodeKind::FUNC_DEF);
    if (peek().kind == TokKind::NAME) {
        fn->text = peek().text;
        advance();
    }
    expect(TokKind::LPAR);
    uint32_t pcnt = 0;
    while (peek().kind != TokKind::RPAR && peek().kind != TokKind::EOF_TOK) {
        if (peek().kind == TokKind::STAR || peek().kind == TokKind::DOUBLESTAR || peek().kind == TokKind::SLASH) {
            advance();
        }
        if (peek().kind == TokKind::NAME) {
            advance();
            ++pcnt;
            if (match(TokKind::COLON)) (void)parse_expr(0);
            if (match(TokKind::ASSIGN)) (void)parse_expr(0);
        } else {
            advance();
        }
        if (!match(TokKind::COMMA)) break;
    }
    expect(TokKind::RPAR);
    fn->item_count = pcnt;
    if (match(TokKind::ARROW)) {
        fn->extra = parse_expr(0);
    }
    expect(TokKind::COLON);
    fn->left = parse_block();
    return fn;
}

AstNode *PrattParser::parse_class() {
    advance(); // class
    AstNode *cl = make_node(NodeKind::CLASS_DEF);
    if (peek().kind == TokKind::NAME) {
        cl->text = peek().text;
        advance();
    }
    if (match(TokKind::LPAR)) {
        while (peek().kind != TokKind::RPAR && peek().kind != TokKind::EOF_TOK) {
            (void)parse_expr(0);
            if (!match(TokKind::COMMA)) break;
        }
        expect(TokKind::RPAR);
    }
    expect(TokKind::COLON);
    cl->left = parse_block();
    return cl;
}

AstNode *PrattParser::parse_for() {
    advance(); // for
    AstNode *f = make_node(NodeKind::FOR_STMT);
    f->left = parse_expr(45);
    expect(TokKind::KW_IN);
    f->right = parse_expr(0);
    expect(TokKind::COLON);
    f->extra = parse_block();
    return f;
}

AstNode *PrattParser::parse_while() {
    advance(); // while
    AstNode *w = make_node(NodeKind::WHILE_STMT);
    w->left = parse_expr(0);
    expect(TokKind::COLON);
    w->right = parse_block();
    return w;
}

AstNode *PrattParser::parse_match() {
    advance(); // match
    AstNode *m = make_node(NodeKind::MATCH_STMT);
    m->left = parse_expr(0);
    expect(TokKind::COLON);
    while (match(TokKind::NEWLINE)) {}
    expect(TokKind::INDENT);
    AstNode *arms[32];
    uint32_t c = 0;
    while (peek().kind == TokKind::KW_CASE) {
        advance();
        AstNode *arm = make_node(NodeKind::CASE_ARM);
        arm->left = parse_expr(0);
        if (match(TokKind::KW_IF)) {
            arm->extra = parse_expr(0);
        }
        expect(TokKind::COLON);
        arm->right = parse_block();
        if (c < 32) arms[c++] = arm;
    }
    expect(TokKind::DEDENT);
    m->item_count = c;
    m->items = arena_->alloc_ptrs(c);
    for (uint32_t i = 0; i < c; ++i) m->items[i] = arms[i];
    return m;
}

AstNode *PrattParser::parse_stmt() {
    while (match(TokKind::AT)) {
        (void)parse_expr(0);
        match(TokKind::NEWLINE);
    }
    switch (peek().kind) {
        case TokKind::KW_ASYNC:
            advance();
            if (peek().kind == TokKind::KW_DEF) return parse_def(true);
            if (peek().kind == TokKind::KW_FOR) return parse_for();
            return parse_stmt();
        case TokKind::KW_DEF:   return parse_def(false);
        case TokKind::KW_CLASS: return parse_class();
        case TokKind::KW_IF:    return parse_if();
        case TokKind::KW_FOR:   return parse_for();
        case TokKind::KW_WHILE: return parse_while();
        case TokKind::KW_MATCH: return parse_match();
        case TokKind::KW_RETURN: {
            advance();
            AstNode *r = make_node(NodeKind::RETURN_STMT);
            if (peek().kind != TokKind::NEWLINE && peek().kind != TokKind::SEMI) {
                r->left = parse_expr(0);
            }
            match(TokKind::NEWLINE);
            return r;
        }
        case TokKind::KW_PASS:
        case TokKind::KW_BREAK:
        case TokKind::KW_CONTINUE: {
            AstNode *s = make_node(NodeKind::EXPR_STMT);
            s->op = peek().kind;
            advance();
            match(TokKind::NEWLINE);
            return s;
        }
        default: {
            AstNode *lhs = parse_expr(0);
            if (match(TokKind::COLON)) {
                (void)parse_expr(0);
            }
            if (peek().kind == TokKind::ASSIGN || peek().kind == TokKind::AUG_OP) {
                TokKind ak = peek().kind;
                advance();
                AstNode *asg = make_node(NodeKind::ASSIGN_STMT);
                asg->op = ak;
                asg->left = lhs;
                asg->right = parse_expr(0);
                match(TokKind::NEWLINE);
                return asg;
            }
            AstNode *es = make_node(NodeKind::EXPR_STMT);
            es->left = lhs;
            match(TokKind::NEWLINE);
            return es;
        }
    }
}

AstNode *PrattParser::parse_module() {
    AstNode *mod = make_node(NodeKind::MODULE);
    AstNode *tmp[128];
    uint32_t c = 0;
    while (peek().kind != TokKind::EOF_TOK) {
        if (match(TokKind::NEWLINE) || match(TokKind::SEMI)) continue;
        AstNode *st = parse_stmt();
        if (c < 128) tmp[c++] = st;
    }
    mod->item_count = c;
    mod->items = arena_->alloc_ptrs(c);
    for (uint32_t i = 0; i < c; ++i) mod->items[i] = tmp[i];
    return mod;
}

} // namespace py312
