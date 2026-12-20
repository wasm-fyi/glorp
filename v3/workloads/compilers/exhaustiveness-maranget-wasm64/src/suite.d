module suite;
import types;
import pattern;

extern(C) @nogc nothrow:

struct MatchCase {
    int type_id;
    int[24] arms;
    int n_arms;
    bool expect_exhaustive;
    int min_redundant;
}

// Helper shorthand constructors
private int w(PatArena* a) { return pat_wild(a); }
private int b_f(PatArena* a) { return pat_ctor(a, TypeId.Bool, 0, 0); }
private int b_t(PatArena* a) { return pat_ctor(a, TypeId.Bool, 1, 0); }
private int opt_none(PatArena* a) { return pat_ctor(a, TypeId.Option, 0, 0); }
private int opt_some(PatArena* a, int x) { return pat_ctor(a, TypeId.Option, 1, 1, x); }
private int nil(PatArena* a) { return pat_ctor(a, TypeId.List, 0, 0); }
private int cons(PatArena* a, int h, int t) { return pat_ctor(a, TypeId.List, 1, 2, h, t); }
private int mkpair(PatArena* a, int b, int o) { return pat_ctor(a, TypeId.Pair, 0, 2, b, o); }
private int op(PatArena* a, int t) { return pat_ctor(a, TypeId.Op, t, 0); }
private int lit(PatArena* a, int x) { return pat_ctor(a, TypeId.Expr, 0, 1, x); }
private int evar(PatArena* a, int x) { return pat_ctor(a, TypeId.Expr, 1, 1, x); }
private int neg(PatArena* a, int e) { return pat_ctor(a, TypeId.Expr, 2, 1, e); }
private int bin(PatArena* a, int o, int l, int r) { return pat_ctor(a, TypeId.Expr, 3, 3, o, l, r); }
private int leaf(PatArena* a, int x) { return pat_ctor(a, TypeId.Tree, 0, 1, x); }
private int node(PatArena* a, int l, int c, int r) { return pat_ctor(a, TypeId.Tree, 1, 3, l, c, r); }
private int col(PatArena* a, int t) { return pat_ctor(a, TypeId.Color, t, 0); }
private int col_a(PatArena* a, int x) { return pat_ctor(a, TypeId.Color, 3, 1, x); }
private int res_ok(PatArena* a, int t) { return pat_ctor(a, TypeId.Result, 0, 1, t); }
private int res_err(PatArena* a, int c) { return pat_ctor(a, TypeId.Result, 1, 1, c); }
private int pkt_ping(PatArena* a, int x) { return pat_ctor(a, TypeId.Packet, 0, 1, x); }
private int pkt_data(PatArena* a, int o, int l) { return pat_ctor(a, TypeId.Packet, 1, 2, o, l); }
private int pkt_close(PatArena* a, int b, int r) { return pat_ctor(a, TypeId.Packet, 2, 2, b, r); }

int build_match_suite(PatArena* a, MatchCase* cases, int max_cases) {
    int n = 0;

    // 1. Exhaustive Expr optimizer with nested patterns + wildcard fallback
    if (n < max_cases) {
        MatchCase c;
        c.type_id = TypeId.Expr;
        int k = 0;
        c.arms[k++] = bin(a, pat_or(a, op(a, 0), op(a, 1)), w(a), lit(a, pat_lit(a, 0)));
        c.arms[k++] = bin(a, op(a, 2), lit(a, pat_lit(a, 1)), w(a));
        c.arms[k++] = bin(a, op(a, 2), w(a), lit(a, pat_lit(a, 0)));
        c.arms[k++] = neg(a, neg(a, w(a)));
        c.arms[k++] = neg(a, lit(a, w(a)));
        c.arms[k++] = bin(a, w(a), w(a), w(a));
        c.arms[k++] = lit(a, w(a));
        c.arms[k++] = evar(a, w(a));
        c.arms[k++] = neg(a, w(a));
        // Redundant arm shadowed by neg(_)
        c.arms[k++] = neg(a, evar(a, w(a)));
        c.n_arms = k;
        c.expect_exhaustive = true;
        c.min_redundant = 1;
        cases[n++] = c;
    }

    // 2. Non-exhaustive Expr match missing Div and Neg(Bin(...))
    if (n < max_cases) {
        MatchCase c;
        c.type_id = TypeId.Expr;
        int k = 0;
        c.arms[k++] = lit(a, w(a));
        c.arms[k++] = evar(a, w(a));
        c.arms[k++] = neg(a, lit(a, w(a)));
        c.arms[k++] = neg(a, evar(a, w(a)));
        c.arms[k++] = neg(a, neg(a, w(a)));
        c.arms[k++] = bin(a, pat_or(a, op(a, 0), op(a, 1)), w(a), w(a));
        c.arms[k++] = bin(a, op(a, 2), w(a), w(a));
        c.n_arms = k;
        c.expect_exhaustive = false;
        c.min_redundant = 0;
        cases[n++] = c;
    }

    // 3. Red-black-like Tree rebalancing match (classic 4 rotations + fallback, testing deep nested constructors)
    if (n < max_cases) {
        MatchCase c;
        c.type_id = TypeId.Tree;
        int k = 0;
        // B(R(R(a,x,b),y,c), z, d)
        c.arms[k++] = node(a, node(a, node(a, w(a), b_t(a), w(a)), b_t(a), w(a)), b_f(a), w(a));
        // B(R(a,x,R(b,y,c)), z, d)
        c.arms[k++] = node(a, node(a, w(a), b_t(a), node(a, w(a), b_t(a), w(a))), b_f(a), w(a));
        // B(a, x, R(R(b,y,c),z,d))
        c.arms[k++] = node(a, w(a), b_f(a), node(a, node(a, w(a), b_t(a), w(a)), b_t(a), w(a)));
        // B(a, x, R(b,y,R(c,z,d)))
        c.arms[k++] = node(a, w(a), b_f(a), node(a, w(a), b_t(a), node(a, w(a), b_t(a), w(a))));
        // Non-exhaustive: missing Leaf(_) and B(Leaf, False, Leaf) and Node(_, True, _)
        c.n_arms = k;
        c.expect_exhaustive = false;
        c.min_redundant = 0;
        cases[n++] = c;
    }

    // 4. Exhaustive Tree match with overlapping subpatterns and redundant arm
    if (n < max_cases) {
        MatchCase c;
        c.type_id = TypeId.Tree;
        int k = 0;
        c.arms[k++] = leaf(a, pat_lit(a, 0));
        c.arms[k++] = leaf(a, w(a));
        c.arms[k++] = node(a, leaf(a, w(a)), b_t(a), w(a));
        c.arms[k++] = node(a, w(a), b_t(a), leaf(a, w(a)));
        c.arms[k++] = node(a, w(a), b_t(a), w(a));
        c.arms[k++] = node(a, w(a), b_f(a), w(a));
        // Redundant: already covered by node(_, True, _)
        c.arms[k++] = node(a, leaf(a, pat_lit(a, 1)), b_t(a), leaf(a, pat_lit(a, 2)));
        c.n_arms = k;
        c.expect_exhaustive = true;
        c.min_redundant = 1;
        cases[n++] = c;
    }

    // 5. Packet protocol decoder with Or-patterns, nested List/Option/Result/Color
    if (n < max_cases) {
        MatchCase c;
        c.type_id = TypeId.Packet;
        int k = 0;
        c.arms[k++] = pkt_ping(a, pat_or(a, pat_lit(a, 0), pat_lit(a, 1)));
        c.arms[k++] = pkt_ping(a, w(a));
        c.arms[k++] = pkt_data(a, opt_none(a), nil(a));
        c.arms[k++] = pkt_data(a, opt_some(a, w(a)), cons(a, w(a), w(a)));
        c.arms[k++] = pkt_close(a, b_t(a), res_ok(a, w(a)));
        c.arms[k++] = pkt_close(a, b_f(a), res_err(a, pat_or(a, col(a, 0), col(a, 1))));
        // Non-exhaustive: missing Data(None, Cons), Data(Some, Nil), Close(True, Err), Close(False, Ok), Close(False, Err(Blue/Alpha))
        c.n_arms = k;
        c.expect_exhaustive = false;
        c.min_redundant = 0;
        cases[n++] = c;
    }

    // 6. Exhaustive Packet decoder using Or-patterns & nested wildcards
    if (n < max_cases) {
        MatchCase c;
        c.type_id = TypeId.Packet;
        int k = 0;
        c.arms[k++] = pkt_ping(a, w(a));
        c.arms[k++] = pkt_data(a, opt_none(a), w(a));
        c.arms[k++] = pkt_data(a, opt_some(a, w(a)), nil(a));
        c.arms[k++] = pkt_data(a, opt_some(a, w(a)), cons(a, w(a), w(a)));
        c.arms[k++] = pkt_close(a, w(a), res_ok(a, w(a)));
        c.arms[k++] = pkt_close(a, w(a), res_err(a, pat_or(a, col(a, 0), col(a, 1))));
        c.arms[k++] = pkt_close(a, w(a), res_err(a, pat_or(a, col(a, 2), col_a(a, w(a)))));
        c.n_arms = k;
        c.expect_exhaustive = true;
        c.min_redundant = 0;
        cases[n++] = c;
    }

    // 7..36: Procedurally generated multi-depth algebraic matches across List, Pair, Result, Expr, Tree, Packet
    ulong rng = 0x9e3779b97f4a7c15UL;
    for (int idx = 0; idx < 30 && n < max_cases; idx++) {
        rng = (rng + 0x9e3779b97f4a7c15UL);
        ulong z = rng;
        z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
        z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
        z ^= z >> 31;

        MatchCase c;
        int sel = idx % 5;
        if (sel == 0) {
            c.type_id = TypeId.List;
            int k = 0;
            c.arms[k++] = nil(a);
            c.arms[k++] = cons(a, pat_lit(a, cast(int)(z & 3)), nil(a));
            c.arms[k++] = cons(a, pat_lit(a, cast(int)((z >> 2) & 3)), cons(a, w(a), nil(a)));
            if ((z & 8) != 0) {
                c.arms[k++] = cons(a, w(a), cons(a, w(a), w(a)));
                c.arms[k++] = cons(a, pat_lit(a, 99), w(a)); // redundant if covered or useful if Nil missing
                c.expect_exhaustive = false; // cons(_, nil) for other ints still missing!
            } else {
                c.arms[k++] = cons(a, w(a), w(a));
                c.arms[k++] = cons(a, pat_lit(a, 5), cons(a, w(a), nil(a))); // redundant!
                c.expect_exhaustive = true;
            }
            c.n_arms = k;
            c.min_redundant = (sel == 0 && (z & 8) == 0) ? 1 : 0;
        } else if (sel == 1) {
            c.type_id = TypeId.Pair;
            int k = 0;
            c.arms[k++] = mkpair(a, b_t(a), opt_none(a));
            c.arms[k++] = mkpair(a, b_t(a), opt_some(a, pat_lit(a, cast(int)(z & 7))));
            c.arms[k++] = mkpair(a, b_f(a), opt_none(a));
            if ((z & 16) != 0) {
                c.arms[k++] = mkpair(a, b_t(a), opt_some(a, w(a)));
                c.arms[k++] = mkpair(a, b_f(a), opt_some(a, w(a)));
                c.arms[k++] = mkpair(a, pat_or(a, b_t(a), b_f(a)), opt_none(a)); // redundant
                c.expect_exhaustive = true;
                c.min_redundant = 1;
            } else {
                c.arms[k++] = mkpair(a, b_f(a), opt_some(a, pat_lit(a, 0)));
                c.expect_exhaustive = false;
                c.min_redundant = 0;
            }
            c.n_arms = k;
        } else if (sel == 2) {
            c.type_id = TypeId.Result;
            int k = 0;
            c.arms[k++] = res_ok(a, leaf(a, pat_lit(a, cast(int)(z & 3))));
            c.arms[k++] = res_ok(a, node(a, w(a), b_t(a), w(a)));
            c.arms[k++] = res_err(a, pat_or(a, col(a, 0), col(a, 2)));
            if ((z & 32) != 0) {
                c.arms[k++] = res_ok(a, w(a));
                c.arms[k++] = res_err(a, col(a, 1));
                c.arms[k++] = res_err(a, col_a(a, w(a)));
                c.expect_exhaustive = true;
            } else {
                c.arms[k++] = res_err(a, col_a(a, pat_lit(a, 255)));
                c.expect_exhaustive = false;
            }
            c.n_arms = k;
            c.min_redundant = 0;
        } else if (sel == 3) {
            c.type_id = TypeId.Expr;
            int k = 0;
            int op_a = cast(int)(z & 3);
            int op_b = cast(int)((z + 1) & 3);
            c.arms[k++] = bin(a, op(a, op_a), lit(a, w(a)), lit(a, w(a)));
            c.arms[k++] = bin(a, op(a, op_b), evar(a, w(a)), w(a));
            c.arms[k++] = neg(a, bin(a, op(a, op_a), w(a), w(a)));
            c.arms[k++] = lit(a, pat_lit(a, 0));
            c.arms[k++] = evar(a, pat_lit(a, 0));
            c.n_arms = k;
            c.expect_exhaustive = false;
            c.min_redundant = 0;
        } else {
            c.type_id = TypeId.Tree;
            int k = 0;
            c.arms[k++] = leaf(a, pat_or(a, pat_lit(a, 0), pat_lit(a, 1)));
            c.arms[k++] = node(a, leaf(a, w(a)), b_t(a), leaf(a, w(a)));
            c.arms[k++] = node(a, node(a, w(a), b_f(a), w(a)), b_t(a), w(a));
            c.arms[k++] = node(a, w(a), b_f(a), leaf(a, w(a)));
            if ((z & 64) != 0) {
                c.arms[k++] = leaf(a, w(a));
                c.arms[k++] = node(a, w(a), w(a), w(a));
                c.arms[k++] = node(a, leaf(a, w(a)), b_f(a), leaf(a, w(a))); // redundant
                c.expect_exhaustive = true;
                c.min_redundant = 1;
            } else {
                c.expect_exhaustive = false;
                c.min_redundant = 0;
            }
            c.n_arms = k;
        }

        cases[n++] = c;
    }

    return n;
}
