#include "parser.hpp"

namespace rego {

namespace {

inline bool is_alpha(char c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_';
}
inline bool is_digit(char c) { return c >= '0' && c <= '9'; }
inline bool is_alnum(char c) { return is_alpha(c) || is_digit(c); }

} // namespace

void RegoParser::skip_ws_and_comments() {
    while (pos_ < len_) {
        char c = src_[pos_];
        if (c == ' ' || c == '\t' || c == '\r' || c == '\n') {
            pos_++;
        } else if (c == '#') {
            while (pos_ < len_ && src_[pos_] != '\n') pos_++;
        } else {
            break;
        }
    }
}

RegoParser::Token RegoParser::next_token() {
    skip_ws_and_comments();
    if (pos_ >= len_) return Token{TokKind::Eof, {}, 0.0};

    char c = src_[pos_];
    if (c == '{') { pos_++; return Token{TokKind::LBrace, StrView(src_ + pos_ - 1, 1), 0.0}; }
    if (c == '}') { pos_++; return Token{TokKind::RBrace, StrView(src_ + pos_ - 1, 1), 0.0}; }
    if (c == '[') { pos_++; return Token{TokKind::LBracket, StrView(src_ + pos_ - 1, 1), 0.0}; }
    if (c == ']') { pos_++; return Token{TokKind::RBracket, StrView(src_ + pos_ - 1, 1), 0.0}; }
    if (c == '(') { pos_++; return Token{TokKind::LParen, StrView(src_ + pos_ - 1, 1), 0.0}; }
    if (c == ')') { pos_++; return Token{TokKind::RParen, StrView(src_ + pos_ - 1, 1), 0.0}; }
    if (c == '.') { pos_++; return Token{TokKind::Dot, StrView(src_ + pos_ - 1, 1), 0.0}; }
    if (c == ',') { pos_++; return Token{TokKind::Comma, StrView(src_ + pos_ - 1, 1), 0.0}; }
    if (c == ';') { pos_++; return Token{TokKind::Semicolon, StrView(src_ + pos_ - 1, 1), 0.0}; }

    if (c == ':') {
        if (pos_ + 1 < len_ && src_[pos_ + 1] == '=') {
            pos_ += 2;
            return Token{TokKind::Assign, StrView(src_ + pos_ - 2, 2), 0.0};
        }
        pos_++;
        return Token{TokKind::Colon, StrView(src_ + pos_ - 1, 1), 0.0};
    }
    if (c == '=') {
        if (pos_ + 1 < len_ && src_[pos_ + 1] == '=') {
            pos_ += 2;
            return Token{TokKind::Eq, StrView(src_ + pos_ - 2, 2), 0.0};
        }
        pos_++;
        return Token{TokKind::Unify, StrView(src_ + pos_ - 1, 1), 0.0};
    }
    if (c == '!' && pos_ + 1 < len_ && src_[pos_ + 1] == '=') {
        pos_ += 2;
        return Token{TokKind::Ne, StrView(src_ + pos_ - 2, 2), 0.0};
    }
    if (c == '<') {
        if (pos_ + 1 < len_ && src_[pos_ + 1] == '=') {
            pos_ += 2;
            return Token{TokKind::Le, StrView(src_ + pos_ - 2, 2), 0.0};
        }
        pos_++;
        return Token{TokKind::Lt, StrView(src_ + pos_ - 1, 1), 0.0};
    }
    if (c == '>') {
        if (pos_ + 1 < len_ && src_[pos_ + 1] == '=') {
            pos_ += 2;
            return Token{TokKind::Ge, StrView(src_ + pos_ - 2, 2), 0.0};
        }
        pos_++;
        return Token{TokKind::Gt, StrView(src_ + pos_ - 1, 1), 0.0};
    }

    if (c == '"') {
        pos_++;
        StrBuf buf;
        while (pos_ < len_ && src_[pos_] != '"') {
            if (src_[pos_] == '\\' && pos_ + 1 < len_) {
                pos_++;
                char e = src_[pos_++];
                if (e == 'n') buf.push('\n');
                else if (e == 't') buf.push('\t');
                else if (e == '"') buf.push('"');
                else if (e == '\\') buf.push('\\');
                else buf.push(e);
            } else {
                buf.push(src_[pos_++]);
            }
        }
        if (pos_ < len_ && src_[pos_] == '"') pos_++;
        else has_error_ = true;
        return Token{TokKind::String, buf.copy_into(arena_), 0.0};
    }

    if (is_digit(c) || (c == '-' && pos_ + 1 < len_ && is_digit(src_[pos_ + 1]))) {
        uint32_t start = pos_;
        bool neg = false;
        if (c == '-') { neg = true; pos_++; }
        double val = 0.0;
        while (pos_ < len_ && is_digit(src_[pos_])) {
            val = val * 10.0 + (src_[pos_++] - '0');
        }
        if (pos_ < len_ && src_[pos_] == '.' && pos_ + 1 < len_ && is_digit(src_[pos_ + 1])) {
            pos_++;
            double frac = 0.1;
            while (pos_ < len_ && is_digit(src_[pos_])) {
                val += (src_[pos_++] - '0') * frac;
                frac *= 0.1;
            }
        }
        if (neg) val = -val;
        return Token{TokKind::Number, StrView(src_ + start, pos_ - start), val};
    }

    if (is_alpha(c)) {
        uint32_t start = pos_;
        while (pos_ < len_ && is_alnum(src_[pos_])) pos_++;
        return Token{TokKind::Ident, arena_.copy_str(src_ + start, pos_ - start), 0.0};
    }

    has_error_ = true;
    pos_++;
    return Token{TokKind::Eof, {}, 0.0};
}

bool RegoParser::match(TokKind k) {
    if (cur_.kind == k) {
        advance();
        return true;
    }
    return false;
}

bool RegoParser::expect(TokKind k) {
    if (!match(k)) {
        has_error_ = true;
        return false;
    }
    return true;
}

bool RegoParser::is_kw(const char *kw) const {
    return cur_.kind == TokKind::Ident && cur_.text.equals_cstr(kw);
}

uint16_t RegoParser::intern_var(StrView name) {
    if (name.equals_cstr("_")) return fresh_wildcard();
    for (uint32_t i = 0; i < cur_vars_.size(); ++i) {
        if (cur_vars_[i].equals(name)) return static_cast<uint16_t>(i);
    }
    uint16_t id = static_cast<uint16_t>(cur_vars_.size());
    cur_vars_.push(name);
    return id;
}

uint16_t RegoParser::fresh_wildcard() {
    StrBuf sb;
    sb.append("_$");
    sb.append_u64(wildcard_counter_++);
    uint16_t id = static_cast<uint16_t>(cur_vars_.size());
    cur_vars_.push(sb.copy_into(arena_));
    return id;
}

Term *RegoParser::parse_primary() {
    if (cur_.kind == TokKind::String) {
        Term *t = arena_.alloc<Term>(1);
        t->kind = TermKind::Lit;
        t->lit = make_string(arena_, cur_.text);
        advance();
        return t;
    }
    if (cur_.kind == TokKind::Number) {
        Term *t = arena_.alloc<Term>(1);
        t->kind = TermKind::Lit;
        t->lit = make_number(arena_, cur_.num_val);
        advance();
        return t;
    }
    if (is_kw("true")) {
        advance();
        Term *t = arena_.alloc<Term>(1);
        t->kind = TermKind::Lit;
        t->lit = make_bool(arena_, true);
        return t;
    }
    if (is_kw("false")) {
        advance();
        Term *t = arena_.alloc<Term>(1);
        t->kind = TermKind::Lit;
        t->lit = make_bool(arena_, false);
        return t;
    }
    if (is_kw("null")) {
        advance();
        Term *t = arena_.alloc<Term>(1);
        t->kind = TermKind::Lit;
        t->lit = make_null(arena_);
        return t;
    }
    if (match(TokKind::LBracket)) {
        Vec<Term *> elems;
        if (cur_.kind != TokKind::RBracket) {
            while (!has_error_) {
                elems.push(parse_term());
                if (!match(TokKind::Comma)) break;
                if (cur_.kind == TokKind::RBracket) break;
            }
        }
        expect(TokKind::RBracket);
        Term *t = arena_.alloc<Term>(1);
        t->kind = TermKind::ArrayLit;
        t->args = elems.freeze();
        return t;
    }
    if (match(TokKind::LBrace)) {
        if (match(TokKind::RBrace)) {
            Term *t = arena_.alloc<Term>(1);
            t->kind = TermKind::ObjectLit;
            return t;
        }
        Term *first = parse_term();
        if (match(TokKind::Colon)) {
            Vec<TermObjPair> pairs;
            Term *first_val = parse_term();
            pairs.push(TermObjPair{first, first_val});
            while (match(TokKind::Comma)) {
                if (cur_.kind == TokKind::RBrace) break;
                Term *k = parse_term();
                expect(TokKind::Colon);
                Term *v = parse_term();
                pairs.push(TermObjPair{k, v});
            }
            expect(TokKind::RBrace);
            Term *t = arena_.alloc<Term>(1);
            t->kind = TermKind::ObjectLit;
            t->obj_pairs = pairs.freeze();
            return t;
        } else {
            Vec<Term *> elems;
            elems.push(first);
            while (match(TokKind::Comma)) {
                if (cur_.kind == TokKind::RBrace) break;
                elems.push(parse_term());
            }
            expect(TokKind::RBrace);
            Term *t = arena_.alloc<Term>(1);
            t->kind = TermKind::SetLit;
            t->args = elems.freeze();
            return t;
        }
    }
    if (cur_.kind == TokKind::Ident) {
        StrView ident = cur_.text;
        advance();
        // Check namespaced builtin call like regex.match(...) or net.cidr_contains(...)
        if (cur_.kind == TokKind::Dot) {
            // Peek ahead: parse ref or call
            Term *base = arena_.alloc<Term>(1);
            base->kind = TermKind::Var;
            base->name = ident;
            base->is_wildcard = ident.equals_cstr("_");
            if (!ident.equals_cstr("input") && !ident.equals_cstr("data")) {
                base->var_id = intern_var(ident);
            }
            Vec<Term *> path;
            while (cur_.kind == TokKind::Dot || cur_.kind == TokKind::LBracket) {
                if (match(TokKind::Dot)) {
                    if (cur_.kind != TokKind::Ident) { has_error_ = true; break; }
                    StrView seg = cur_.text;
                    advance();
                    // If immediately followed by '(', this is a namespaced builtin call!
                    if (cur_.kind == TokKind::LParen && path.empty()) {
                        StrBuf fn;
                        fn.append(ident);
                        fn.push('.');
                        fn.append(seg);
                        advance(); // consume '('
                        Vec<Term *> args;
                        if (cur_.kind != TokKind::RParen) {
                            while (!has_error_) {
                                args.push(parse_term());
                                if (!match(TokKind::Comma)) break;
                            }
                        }
                        expect(TokKind::RParen);
                        Term *call = arena_.alloc<Term>(1);
                        call->kind = TermKind::Call;
                        call->name = fn.copy_into(arena_);
                        call->args = args.freeze();
                        return call;
                    }
                    Term *seg_t = arena_.alloc<Term>(1);
                    seg_t->kind = TermKind::Lit;
                    seg_t->lit = make_string(arena_, seg);
                    path.push(seg_t);
                } else if (match(TokKind::LBracket)) {
                    Term *idx = parse_term();
                    expect(TokKind::RBracket);
                    path.push(idx);
                }
            }
            Term *ref = arena_.alloc<Term>(1);
            ref->kind = TermKind::Ref;
            ref->ref_base = base;
            ref->ref_path = path.freeze();
            return ref;
        }
        // Simple builtin call: count(x), startswith(a, b)
        if (match(TokKind::LParen)) {
            Vec<Term *> args;
            if (cur_.kind != TokKind::RParen) {
                while (!has_error_) {
                    args.push(parse_term());
                    if (!match(TokKind::Comma)) break;
                }
            }
            expect(TokKind::RParen);
            Term *call = arena_.alloc<Term>(1);
            call->kind = TermKind::Call;
            call->name = ident;
            call->args = args.freeze();
            return call;
        }
        // Indexing directly on var: arr[0] or data[x]
        if (cur_.kind == TokKind::LBracket) {
            Term *base = arena_.alloc<Term>(1);
            base->kind = TermKind::Var;
            base->name = ident;
            base->is_wildcard = ident.equals_cstr("_");
            if (!ident.equals_cstr("input") && !ident.equals_cstr("data")) {
                base->var_id = intern_var(ident);
            }
            Vec<Term *> path;
            while (cur_.kind == TokKind::Dot || cur_.kind == TokKind::LBracket) {
                if (match(TokKind::Dot)) {
                    if (cur_.kind != TokKind::Ident) { has_error_ = true; break; }
                    Term *seg_t = arena_.alloc<Term>(1);
                    seg_t->kind = TermKind::Lit;
                    seg_t->lit = make_string(arena_, cur_.text);
                    advance();
                    path.push(seg_t);
                } else if (match(TokKind::LBracket)) {
                    Term *idx = parse_term();
                    expect(TokKind::RBracket);
                    path.push(idx);
                }
            }
            Term *ref = arena_.alloc<Term>(1);
            ref->kind = TermKind::Ref;
            ref->ref_base = base;
            ref->ref_path = path.freeze();
            return ref;
        }

        // Plain variable or root identifier
        Term *t = arena_.alloc<Term>(1);
        t->kind = TermKind::Var;
        t->name = ident;
        t->is_wildcard = ident.equals_cstr("_");
        if (!ident.equals_cstr("input") && !ident.equals_cstr("data")) {
            t->var_id = intern_var(ident);
        }
        return t;
    }

    has_error_ = true;
    return arena_.alloc<Term>(1);
}

Term *RegoParser::parse_term() {
    return parse_primary();
}

Stmt *RegoParser::parse_stmt() {
    if (is_kw("not")) {
        advance();
        Stmt *st = arena_.alloc<Stmt>(1);
        st->kind = StmtKind::Not;
        st->negated = parse_stmt();
        return st;
    }
    if (is_kw("some")) {
        advance();
        if (cur_.kind != TokKind::Ident) { has_error_ = true; return arena_.alloc<Stmt>(1); }
        StrView v1 = cur_.text;
        advance();
        int32_t key_var = -1;
        int32_t val_var = -1;
        if (match(TokKind::Comma)) {
            if (cur_.kind != TokKind::Ident) { has_error_ = true; return arena_.alloc<Stmt>(1); }
            StrView v2 = cur_.text;
            advance();
            key_var = intern_var(v1);
            val_var = intern_var(v2);
        } else {
            val_var = intern_var(v1);
        }
        if (!is_kw("in")) { has_error_ = true; return arena_.alloc<Stmt>(1); }
        advance();
        Term *coll = parse_term();
        Stmt *st = arena_.alloc<Stmt>(1);
        st->kind = StmtKind::SomeIn;
        st->some_key_var = key_var;
        st->some_val_var = val_var;
        st->rhs = coll;
        return st;
    }

    Term *lhs = parse_term();
    if (match(TokKind::Assign)) {
        Stmt *st = arena_.alloc<Stmt>(1);
        st->kind = StmtKind::Assign;
        st->lhs = lhs;
        st->rhs = parse_term();
        return st;
    }
    if (match(TokKind::Unify)) {
        Stmt *st = arena_.alloc<Stmt>(1);
        st->kind = StmtKind::Unify;
        st->lhs = lhs;
        st->rhs = parse_term();
        return st;
    }
    if (match(TokKind::Eq)) {
        Stmt *st = arena_.alloc<Stmt>(1);
        st->kind = StmtKind::Compare;
        st->cmp_op = CmpOp::Eq;
        st->lhs = lhs;
        st->rhs = parse_term();
        return st;
    }
    if (match(TokKind::Ne)) {
        Stmt *st = arena_.alloc<Stmt>(1);
        st->kind = StmtKind::Compare;
        st->cmp_op = CmpOp::Ne;
        st->lhs = lhs;
        st->rhs = parse_term();
        return st;
    }
    if (match(TokKind::Lt)) {
        Stmt *st = arena_.alloc<Stmt>(1);
        st->kind = StmtKind::Compare;
        st->cmp_op = CmpOp::Lt;
        st->lhs = lhs;
        st->rhs = parse_term();
        return st;
    }
    if (match(TokKind::Le)) {
        Stmt *st = arena_.alloc<Stmt>(1);
        st->kind = StmtKind::Compare;
        st->cmp_op = CmpOp::Le;
        st->lhs = lhs;
        st->rhs = parse_term();
        return st;
    }
    if (match(TokKind::Gt)) {
        Stmt *st = arena_.alloc<Stmt>(1);
        st->kind = StmtKind::Compare;
        st->cmp_op = CmpOp::Gt;
        st->lhs = lhs;
        st->rhs = parse_term();
        return st;
    }
    if (match(TokKind::Ge)) {
        Stmt *st = arena_.alloc<Stmt>(1);
        st->kind = StmtKind::Compare;
        st->cmp_op = CmpOp::Ge;
        st->lhs = lhs;
        st->rhs = parse_term();
        return st;
    }
    if (is_kw("in")) {
        advance();
        Stmt *st = arena_.alloc<Stmt>(1);
        st->kind = StmtKind::Compare;
        st->cmp_op = CmpOp::In;
        st->lhs = lhs;
        st->rhs = parse_term();
        return st;
    }

    Stmt *st = arena_.alloc<Stmt>(1);
    st->kind = StmtKind::Term;
    st->lhs = lhs;
    return st;
}

bool RegoParser::parse_body(Vec<Stmt *> &stmts) {
    if (!expect(TokKind::LBrace)) return false;
    while (!has_error_ && cur_.kind != TokKind::RBrace && cur_.kind != TokKind::Eof) {
        stmts.push(parse_stmt());
        match(TokKind::Semicolon);
    }
    return expect(TokKind::RBrace);
}

bool RegoParser::parse_rule_or_default(Vec<Rule> &rules, Vec<DefaultDecl> &defaults) {
    if (is_kw("default")) {
        advance();
        if (cur_.kind != TokKind::Ident) { has_error_ = true; return false; }
        StrView name = cur_.text;
        advance();
        if (!match(TokKind::Assign)) expect(TokKind::Unify);
        Term *vt = parse_term();
        if (vt->kind != TermKind::Lit) { has_error_ = true; return false; }
        defaults.push(DefaultDecl{name, vt->lit});
        return !has_error_;
    }

    if (cur_.kind != TokKind::Ident) {
        has_error_ = true;
        return false;
    }

    cur_vars_.clear();
    wildcard_counter_ = 0;

    Rule rule{};
    rule.id = rules.size();
    rule.head_name = cur_.text;
    advance();

    if (is_kw("contains")) {
        advance();
        rule.kind = RuleKind::PartialSet;
        rule.key_term = parse_term();
    } else if (match(TokKind::LBracket)) {
        rule.kind = RuleKind::PartialObject;
        rule.key_term = parse_term();
        expect(TokKind::RBracket);
        if (!match(TokKind::Assign)) expect(TokKind::Unify);
        rule.val_term = parse_term();
    } else if (match(TokKind::Assign)) {
        rule.kind = RuleKind::Complete;
        rule.val_term = parse_term();
    } else {
        rule.kind = RuleKind::Complete;
        Term *t = arena_.alloc<Term>(1);
        t->kind = TermKind::Lit;
        t->lit = make_bool(arena_, true);
        rule.val_term = t;
    }

    if (is_kw("if")) advance();

    Vec<Stmt *> body;
    if (cur_.kind == TokKind::LBrace) {
        parse_body(body);
    }
    rule.body = body.freeze();
    rule.num_vars = static_cast<uint16_t>(cur_vars_.size());
    if (rule.num_vars > 0) {
        StrView *vn = arena_.alloc<StrView>(rule.num_vars);
        for (uint32_t i = 0; i < rule.num_vars; ++i) vn[i] = cur_vars_[i];
        rule.var_names = Slice<StrView>{vn, rule.num_vars};
    }

    rules.push(rule);
    return !has_error_;
}

bool RegoParser::parse(StrView source, PolicyModule &out_mod) {
    src_ = source.data;
    len_ = source.len;
    pos_ = 0;
    has_error_ = false;
    advance();

    if (is_kw("package")) {
        advance();
        StrBuf pkg;
        while (cur_.kind == TokKind::Ident) {
            if (pkg.len > 0) pkg.push('.');
            pkg.append(cur_.text);
            advance();
            if (!match(TokKind::Dot)) break;
        }
        out_mod.package_name = pkg.copy_into(arena_);
    }

    Vec<Rule> rules;
    Vec<DefaultDecl> defaults;
    while (!has_error_ && cur_.kind != TokKind::Eof) {
        if (is_kw("import")) {
            advance();
            while (cur_.kind == TokKind::Ident || cur_.kind == TokKind::Dot) advance();
            continue;
        }
        if (!parse_rule_or_default(rules, defaults)) break;
    }

    out_mod.rules = rules.freeze();
    out_mod.defaults = defaults.freeze();
    return !has_error_;
}

} // namespace rego
