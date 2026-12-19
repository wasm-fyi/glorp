#include "sexpr.hpp"

namespace scm {

static SExpr *mk_nil() {
    SExpr *e = alloc_obj<SExpr>();
    e->kind = SExprKind::Nil;
    return e;
}

static SExpr *mk_int(int32_t v) {
    SExpr *e = alloc_obj<SExpr>();
    e->kind = SExprKind::Int;
    e->ival = v;
    return e;
}

static SExpr *mk_bool(bool b) {
    SExpr *e = alloc_obj<SExpr>();
    e->kind = SExprKind::Bool;
    e->ival = b ? 1 : 0;
    return e;
}

static SExpr *mk_sym(SymId s) {
    SExpr *e = alloc_obj<SExpr>();
    e->kind = SExprKind::Sym;
    e->sym = s;
    return e;
}

static SExpr *mk_pair(SExpr *a, SExpr *d) {
    SExpr *e = alloc_obj<SExpr>();
    e->kind = SExprKind::Pair;
    e->car = a;
    e->cdr = d;
    return e;
}

struct SParser {
    const Vec<Token> &toks;
    SymTable &syms;
    uint32_t pos = 0;
    SymId sym_quote;

    SParser(const Vec<Token> &t, SymTable &s)
        : toks(t), syms(s), sym_quote(s.intern_cstr("quote")) {}

    const Token &peek() const { return toks[pos]; }
    const Token &bump() {
        const Token &t = toks[pos];
        if (pos + 1 < toks.len) pos++;
        return t;
    }

    SExpr *parse_datum() {
        const Token &t = peek();
        if (t.kind == TokKind::Int) {
            bump();
            return mk_int(t.ival);
        }
        if (t.kind == TokKind::Bool) {
            bump();
            return mk_bool(t.ival != 0);
        }
        if (t.kind == TokKind::Sym) {
            bump();
            return mk_sym(t.sym);
        }
        if (t.kind == TokKind::Quote) {
            bump();
            SExpr *d = parse_datum();
            return mk_pair(mk_sym(sym_quote), mk_pair(d, mk_nil()));
        }
        if (t.kind == TokKind::LParen) {
            bump();
            return parse_list();
        }
        __builtin_trap();
    }

    SExpr *parse_list() {
        if (peek().kind == TokKind::RParen) {
            bump();
            return mk_nil();
        }
        SExpr *head = parse_datum();
        if (peek().kind == TokKind::Dot) {
            bump();
            SExpr *tail = parse_datum();
            if (peek().kind != TokKind::RParen) __builtin_trap();
            bump();
            return mk_pair(head, tail);
        }
        SExpr *rest = parse_list();
        return mk_pair(head, rest);
    }
};

Vec<SExpr *> parse_scheme(const Vec<Token> &toks, SymTable &syms) {
    SParser p(toks, syms);
    Vec<SExpr *> forms;
    while (p.peek().kind != TokKind::Eof) {
        forms.push(p.parse_datum());
    }
    return forms;
}

// ============================================================================
// R5RS Scheme Macro & Derived-Form Expander -> CoreExpr
// ============================================================================

static CoreExpr *mk_core(CoreKind k) {
    CoreExpr *e = alloc_obj<CoreExpr>();
    e->kind = k;
    return e;
}

static CoreExpr *mk_c_int(int32_t v) {
    CoreExpr *e = mk_core(CoreKind::Int);
    e->ival = v;
    return e;
}

static CoreExpr *mk_c_bool(bool b) {
    CoreExpr *e = mk_core(CoreKind::Bool);
    e->ival = b ? 1 : 0;
    return e;
}

static CoreExpr *mk_c_nil() { return mk_core(CoreKind::Nil); }

static CoreExpr *mk_c_var(SymId s) {
    CoreExpr *e = mk_core(CoreKind::Var);
    e->sym = s;
    return e;
}

static CoreExpr *mk_c_prim(PrimOp op, Vec<CoreExpr *> args) {
    CoreExpr *e = mk_core(CoreKind::Prim);
    e->prim = op;
    e->args = args;
    return e;
}

static CoreExpr *mk_c_prim2(PrimOp op, CoreExpr *x, CoreExpr *y) {
    Vec<CoreExpr *> args;
    args.push(x);
    args.push(y);
    return mk_c_prim(op, args);
}

static CoreExpr *mk_c_if(CoreExpr *cond, CoreExpr *t, CoreExpr *f) {
    CoreExpr *e = mk_core(CoreKind::If);
    e->a = cond;
    e->b = t;
    e->c = f;
    return e;
}

static CoreExpr *mk_c_app(CoreExpr *fn, Vec<CoreExpr *> args) {
    CoreExpr *e = mk_core(CoreKind::App);
    e->a = fn;
    e->args = args;
    return e;
}

static CoreExpr *mk_c_lam(Vec<SymId> params, CoreExpr *body) {
    CoreExpr *e = mk_core(CoreKind::Lambda);
    e->params = params;
    e->a = body;
    return e;
}

static Vec<SExpr *> list_to_vec(SExpr *s) {
    Vec<SExpr *> out;
    while (s && s->kind == SExprKind::Pair) {
        out.push(s->car);
        s = s->cdr;
    }
    return out;
}

struct Expander {
    SymTable &syms;
    SymId s_define, s_lambda, s_let, s_letstar, s_letrec, s_if, s_cond, s_else;
    SymId s_and, s_or, s_begin, s_quote, s_list, s_callcc, s_callcc_long;
    SymId s_add, s_sub, s_mul, s_div, s_mod, s_eq, s_lt, s_le, s_gt, s_ge;
    SymId s_zerop, s_not, s_cons, s_car, s_cdr, s_nullp, s_pairp, s_nump, s_eqp;
    SymId s_cadr, s_cddr, s_caar, s_caddr;

    explicit Expander(SymTable &st) : syms(st) {
        s_define = st.intern_cstr("define");
        s_lambda = st.intern_cstr("lambda");
        s_let = st.intern_cstr("let");
        s_letstar = st.intern_cstr("let*");
        s_letrec = st.intern_cstr("letrec");
        s_if = st.intern_cstr("if");
        s_cond = st.intern_cstr("cond");
        s_else = st.intern_cstr("else");
        s_and = st.intern_cstr("and");
        s_or = st.intern_cstr("or");
        s_begin = st.intern_cstr("begin");
        s_quote = st.intern_cstr("quote");
        s_list = st.intern_cstr("list");
        s_callcc = st.intern_cstr("call/cc");
        s_callcc_long = st.intern_cstr("call-with-current-continuation");
        s_add = st.intern_cstr("+");
        s_sub = st.intern_cstr("-");
        s_mul = st.intern_cstr("*");
        s_div = st.intern_cstr("/");
        s_mod = st.intern_cstr("modulo");
        s_eq = st.intern_cstr("=");
        s_lt = st.intern_cstr("<");
        s_le = st.intern_cstr("<=");
        s_gt = st.intern_cstr(">");
        s_ge = st.intern_cstr(">=");
        s_zerop = st.intern_cstr("zero?");
        s_not = st.intern_cstr("not");
        s_cons = st.intern_cstr("cons");
        s_car = st.intern_cstr("car");
        s_cdr = st.intern_cstr("cdr");
        s_nullp = st.intern_cstr("null?");
        s_pairp = st.intern_cstr("pair?");
        s_nump = st.intern_cstr("number?");
        s_eqp = st.intern_cstr("eq?");
        s_cadr = st.intern_cstr("cadr");
        s_cddr = st.intern_cstr("cddr");
        s_caar = st.intern_cstr("caar");
        s_caddr = st.intern_cstr("caddr");
    }

    CoreExpr *expand_quote(SExpr *d) {
        if (d->kind == SExprKind::Int) return mk_c_int(d->ival);
        if (d->kind == SExprKind::Bool) return mk_c_bool(d->ival != 0);
        if (d->kind == SExprKind::Nil) return mk_c_nil();
        if (d->kind == SExprKind::Sym) return mk_c_int(static_cast<int32_t>(d->sym));
        if (d->kind == SExprKind::Pair) {
            return mk_c_prim2(PrimOp::Cons, expand_quote(d->car), expand_quote(d->cdr));
        }
        return mk_c_nil();
    }

    CoreExpr *expand_body(const Vec<SExpr *> &forms, uint32_t start) {
        // Support internal defines inside lambda/let bodies by lifting them to LetRec
        Vec<SymId> def_names;
        Vec<CoreExpr *> def_inits;
        Vec<CoreExpr *> exprs;

        for (uint32_t i = start; i < forms.len; i++) {
            SExpr *f = forms[i];
            if (f->kind == SExprKind::Pair && f->car->kind == SExprKind::Sym &&
                f->car->sym == s_define) {
                Vec<SExpr *> items = list_to_vec(f);
                if (items[1]->kind == SExprKind::Pair) {
                    // (define (name p1 p2 ...) body...)
                    Vec<SExpr *> sig = list_to_vec(items[1]);
                    SymId fname = sig[0]->sym;
                    Vec<SymId> params;
                    for (uint32_t k = 1; k < sig.len; k++) params.push(sig[k]->sym);
                    CoreExpr *lam = mk_c_lam(params, expand_body(items, 2));
                    def_names.push(fname);
                    def_inits.push(lam);
                } else {
                    // (define name expr)
                    def_names.push(items[1]->sym);
                    def_inits.push(expand(items[2]));
                }
            } else {
                exprs.push(expand(f));
            }
        }

        CoreExpr *body = nullptr;
        if (exprs.empty()) {
            body = mk_c_nil();
        } else if (exprs.len == 1) {
            body = exprs[0];
        } else {
            body = mk_core(CoreKind::Begin);
            body->args = exprs;
        }

        if (!def_names.empty()) {
            CoreExpr *lr = mk_core(CoreKind::LetRec);
            lr->params = def_names;
            lr->args = def_inits;
            lr->a = body;
            return lr;
        }
        return body;
    }

    CoreExpr *expand(SExpr *s) {
        if (s->kind == SExprKind::Int) return mk_c_int(s->ival);
        if (s->kind == SExprKind::Bool) return mk_c_bool(s->ival != 0);
        if (s->kind == SExprKind::Nil) return mk_c_nil();
        if (s->kind == SExprKind::Sym) return mk_c_var(s->sym);

        Vec<SExpr *> items = list_to_vec(s);
        if (items.empty()) return mk_c_nil();

        if (items[0]->kind == SExprKind::Sym) {
            SymId head = items[0]->sym;

            if (head == s_quote) {
                return expand_quote(items[1]);
            }
            if (head == s_lambda) {
                Vec<SExpr *> ps = list_to_vec(items[1]);
                Vec<SymId> params;
                for (uint32_t i = 0; i < ps.len; i++) params.push(ps[i]->sym);
                return mk_c_lam(params, expand_body(items, 2));
            }
            if (head == s_if) {
                CoreExpr *cond = expand(items[1]);
                CoreExpr *then_e = expand(items[2]);
                CoreExpr *else_e = (items.len > 3) ? expand(items[3]) : mk_c_bool(false);
                return mk_c_if(cond, then_e, else_e);
            }
            if (head == s_begin) {
                return expand_body(items, 1);
            }
            if (head == s_cond) {
                CoreExpr *cur = mk_c_bool(false);
                for (int32_t i = static_cast<int32_t>(items.len) - 1; i >= 1; i--) {
                    Vec<SExpr *> clause = list_to_vec(items[static_cast<uint32_t>(i)]);
                    if (clause[0]->kind == SExprKind::Sym && clause[0]->sym == s_else) {
                        cur = expand_body(clause, 1);
                    } else {
                        cur = mk_c_if(expand(clause[0]), expand_body(clause, 1), cur);
                    }
                }
                return cur;
            }
            if (head == s_and) {
                if (items.len == 1) return mk_c_bool(true);
                CoreExpr *cur = expand(items[items.len - 1]);
                for (int32_t i = static_cast<int32_t>(items.len) - 2; i >= 1; i--) {
                    cur = mk_c_if(expand(items[static_cast<uint32_t>(i)]), cur, mk_c_bool(false));
                }
                return cur;
            }
            if (head == s_or) {
                if (items.len == 1) return mk_c_bool(false);
                CoreExpr *cur = expand(items[items.len - 1]);
                for (int32_t i = static_cast<int32_t>(items.len) - 2; i >= 1; i--) {
                    SymId tmp = syms.gensym("or");
                    Vec<SymId> ps;
                    ps.push(tmp);
                    CoreExpr *body = mk_c_if(mk_c_var(tmp), mk_c_var(tmp), cur);
                    Vec<CoreExpr *> as;
                    as.push(expand(items[static_cast<uint32_t>(i)]));
                    cur = mk_c_app(mk_c_lam(ps, body), as);
                }
                return cur;
            }
            if (head == s_let) {
                if (items[1]->kind == SExprKind::Sym) {
                    // Named let: (let loop ((x e1) (y e2)) body...)
                    SymId loop_name = items[1]->sym;
                    Vec<SExpr *> binds = list_to_vec(items[2]);
                    Vec<SymId> params;
                    Vec<CoreExpr *> inits;
                    for (uint32_t i = 0; i < binds.len; i++) {
                        Vec<SExpr *> b = list_to_vec(binds[i]);
                        params.push(b[0]->sym);
                        inits.push(expand(b[1]));
                    }
                    CoreExpr *lam = mk_c_lam(params, expand_body(items, 3));
                    CoreExpr *lr = mk_core(CoreKind::LetRec);
                    lr->params.push(loop_name);
                    lr->args.push(lam);
                    lr->a = mk_c_app(mk_c_var(loop_name), inits);
                    return lr;
                } else {
                    Vec<SExpr *> binds = list_to_vec(items[1]);
                    Vec<SymId> params;
                    Vec<CoreExpr *> inits;
                    for (uint32_t i = 0; i < binds.len; i++) {
                        Vec<SExpr *> b = list_to_vec(binds[i]);
                        params.push(b[0]->sym);
                        inits.push(expand(b[1]));
                    }
                    return mk_c_app(mk_c_lam(params, expand_body(items, 2)), inits);
                }
            }
            if (head == s_letstar) {
                Vec<SExpr *> binds = list_to_vec(items[1]);
                CoreExpr *cur = expand_body(items, 2);
                for (int32_t i = static_cast<int32_t>(binds.len) - 1; i >= 0; i--) {
                    Vec<SExpr *> b = list_to_vec(binds[static_cast<uint32_t>(i)]);
                    Vec<SymId> ps;
                    ps.push(b[0]->sym);
                    Vec<CoreExpr *> as;
                    as.push(expand(b[1]));
                    cur = mk_c_app(mk_c_lam(ps, cur), as);
                }
                return cur;
            }
            if (head == s_letrec) {
                Vec<SExpr *> binds = list_to_vec(items[1]);
                CoreExpr *lr = mk_core(CoreKind::LetRec);
                for (uint32_t i = 0; i < binds.len; i++) {
                    Vec<SExpr *> b = list_to_vec(binds[i]);
                    lr->params.push(b[0]->sym);
                    lr->args.push(expand(b[1]));
                }
                lr->a = expand_body(items, 2);
                return lr;
            }
            if (head == s_callcc || head == s_callcc_long) {
                CoreExpr *cc = mk_core(CoreKind::CallCC);
                cc->a = expand(items[1]);
                return cc;
            }
            if (head == s_list) {
                CoreExpr *cur = mk_c_nil();
                for (int32_t i = static_cast<int32_t>(items.len) - 1; i >= 1; i--) {
                    cur = mk_c_prim2(PrimOp::Cons, expand(items[static_cast<uint32_t>(i)]), cur);
                }
                return cur;
            }
            if (head == s_cadr) {
                Vec<CoreExpr *> a1;
                a1.push(expand(items[1]));
                Vec<CoreExpr *> a2;
                a2.push(mk_c_prim(PrimOp::Cdr, a1));
                return mk_c_prim(PrimOp::Car, a2);
            }
            if (head == s_cddr) {
                Vec<CoreExpr *> a1;
                a1.push(expand(items[1]));
                Vec<CoreExpr *> a2;
                a2.push(mk_c_prim(PrimOp::Cdr, a1));
                return mk_c_prim(PrimOp::Cdr, a2);
            }
            if (head == s_caar) {
                Vec<CoreExpr *> a1;
                a1.push(expand(items[1]));
                Vec<CoreExpr *> a2;
                a2.push(mk_c_prim(PrimOp::Car, a1));
                return mk_c_prim(PrimOp::Car, a2);
            }
            if (head == s_caddr) {
                Vec<CoreExpr *> a1;
                a1.push(expand(items[1]));
                Vec<CoreExpr *> a2;
                a2.push(mk_c_prim(PrimOp::Cdr, a1));
                Vec<CoreExpr *> a3;
                a3.push(mk_c_prim(PrimOp::Cdr, a2));
                return mk_c_prim(PrimOp::Car, a3);
            }

            // Variadic arithmetic folding (+, -, *)
            if (head == s_add) {
                if (items.len == 1) return mk_c_int(0);
                CoreExpr *acc = expand(items[1]);
                for (uint32_t i = 2; i < items.len; i++) {
                    acc = mk_c_prim2(PrimOp::Add, acc, expand(items[i]));
                }
                return acc;
            }
            if (head == s_mul) {
                if (items.len == 1) return mk_c_int(1);
                CoreExpr *acc = expand(items[1]);
                for (uint32_t i = 2; i < items.len; i++) {
                    acc = mk_c_prim2(PrimOp::Mul, acc, expand(items[i]));
                }
                return acc;
            }
            if (head == s_sub) {
                if (items.len == 2) return mk_c_prim2(PrimOp::Sub, mk_c_int(0), expand(items[1]));
                CoreExpr *acc = expand(items[1]);
                for (uint32_t i = 2; i < items.len; i++) {
                    acc = mk_c_prim2(PrimOp::Sub, acc, expand(items[i]));
                }
                return acc;
            }

            // Fixed-arity primitives
            PrimOp pop;
            bool is_prim = true;
            if (head == s_div) pop = PrimOp::Div;
            else if (head == s_mod) pop = PrimOp::Mod;
            else if (head == s_eq) pop = PrimOp::Eq;
            else if (head == s_lt) pop = PrimOp::Lt;
            else if (head == s_le) pop = PrimOp::Le;
            else if (head == s_gt) pop = PrimOp::Gt;
            else if (head == s_ge) pop = PrimOp::Ge;
            else if (head == s_zerop) pop = PrimOp::ZeroP;
            else if (head == s_not) pop = PrimOp::Not;
            else if (head == s_cons) pop = PrimOp::Cons;
            else if (head == s_car) pop = PrimOp::Car;
            else if (head == s_cdr) pop = PrimOp::Cdr;
            else if (head == s_nullp) pop = PrimOp::NullP;
            else if (head == s_pairp) pop = PrimOp::PairP;
            else if (head == s_nump) pop = PrimOp::NumP;
            else if (head == s_eqp) pop = PrimOp::EqP;
            else is_prim = false;

            if (is_prim) {
                Vec<CoreExpr *> args;
                for (uint32_t i = 1; i < items.len; i++) args.push(expand(items[i]));
                return mk_c_prim(pop, args);
            }
        }

        // General function application
        CoreExpr *fn = expand(items[0]);
        Vec<CoreExpr *> args;
        for (uint32_t i = 1; i < items.len; i++) args.push(expand(items[i]));
        return mk_c_app(fn, args);
    }
};

CoreExpr *expand_program(const Vec<SExpr *> &forms, SymTable &syms) {
    Expander ex(syms);
    return ex.expand_body(forms, 0);
}

} // namespace scm
