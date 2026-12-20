module programs;
import term;
import krivine;
import mem;

// Standard pure lambda combinators (De Bruijn indexed)
struct CombLib {
    uint id;
    uint k;
    uint ki;
    uint s;
    uint y;
    uint succ;
    uint add;
    uint mul;
    uint exp;
    uint pair;
    uint fst;
    uint snd;
    uint pred;
    uint sub;
    uint iszero;
    uint ctrue;
    uint cfalse;
    uint omega;
}

fn CombLib build_combinators() {
    CombLib lib;
    // I = \x. x
    lib.id = term::mk_abs(term::mk_var(0));
    // K = \x.\y. x
    lib.k = term::mk_abs(term::mk_abs(term::mk_var(1)));
    // KI = \x.\y. y
    lib.ki = term::mk_abs(term::mk_abs(term::mk_var(0)));
    lib.ctrue = lib.k;
    lib.cfalse = lib.ki;

    // S = \x.\y.\z. (x z) (y z)
    lib.s = term::mk_abs(term::mk_abs(term::mk_abs(
        term::mk_app(
            term::mk_app(term::mk_var(2), term::mk_var(0)),
            term::mk_app(term::mk_var(1), term::mk_var(0))
        )
    )));

    // Y = \f. (\x. f (x x)) (\x. f (x x))
    uint half = term::mk_abs(term::mk_app(term::mk_var(1), term::mk_app(term::mk_var(0), term::mk_var(0))));
    lib.y = term::mk_abs(term::mk_app(half, half));

    // omega = (\x. x x) (\x. x x)  [diverges if evaluated strictly!]
    uint om = term::mk_abs(term::mk_app(term::mk_var(0), term::mk_var(0)));
    lib.omega = term::mk_app(om, om);

    // succ = \n.\f.\x. f (n f x)
    lib.succ = term::mk_abs(term::mk_abs(term::mk_abs(
        term::mk_app(term::mk_var(1), term::mk_app2(term::mk_var(2), term::mk_var(1), term::mk_var(0)))
    )));

    // add = \m.\n.\f.\x. m f (n f x)
    lib.add = term::mk_abs(term::mk_abs(term::mk_abs(term::mk_abs(
        term::mk_app2(
            term::mk_var(3),
            term::mk_var(1),
            term::mk_app2(term::mk_var(2), term::mk_var(1), term::mk_var(0))
        )
    ))));

    // mul = \m.\n.\f. m (n f)
    lib.mul = term::mk_abs(term::mk_abs(term::mk_abs(
        term::mk_app(term::mk_var(2), term::mk_app(term::mk_var(1), term::mk_var(0)))
    )));

    // exp = \b.\e. e b
    lib.exp = term::mk_abs(term::mk_abs(term::mk_app(term::mk_var(0), term::mk_var(1))));

    // pair = \a.\b.\f. f a b
    lib.pair = term::mk_abs(term::mk_abs(term::mk_abs(
        term::mk_app2(term::mk_var(0), term::mk_var(2), term::mk_var(1))
    )));
    // fst = \p. p K
    lib.fst = term::mk_abs(term::mk_app(term::mk_var(0), lib.k));
    // snd = \p. p KI
    lib.snd = term::mk_abs(term::mk_app(term::mk_var(0), lib.ki));

    // iszero = \n. n (\_. false) true
    lib.iszero = term::mk_abs(term::mk_app2(term::mk_var(0), term::mk_abs(lib.cfalse), lib.ctrue));

    // pred = \n.\f.\x. n (\g.\h. h (g f)) (\u. x) (\u. u)
    uint step_fn = term::mk_abs(term::mk_abs(
        term::mk_app(term::mk_var(0), term::mk_app(term::mk_var(1), term::mk_var(3)))
    ));
    uint base_fn = term::mk_abs(term::mk_var(1)); // \u. x (x is index 1 inside \u under \f.\x)
    lib.pred = term::mk_abs(term::mk_abs(term::mk_abs(
        term::mk_app3(term::mk_var(2), step_fn, base_fn, lib.id)
    )));

    // sub = \m.\n. n pred m
    lib.sub = term::mk_abs(term::mk_abs(term::mk_app2(term::mk_var(0), lib.pred, term::mk_var(1))));

    return lib;
}

fn ulong run_laziness_and_arithmetic() {
    term::reset_terms();
    krivine::reset_machine();
    CombLib lib = build_combinators();
    ulong h = 14695981039346656037;

    // 1. Call-by-name laziness: K 42 omega -> 42 (drops diverging omega thunk!)
    uint c42 = term::mk_church_nat(42);
    uint k_test = term::mk_app2(lib.k, c42, lib.omega);
    bool ok = false;
    uint v = krivine::read_church_nat({ k_test, krivine::ENV_NIL }, 100, &ok);
    if (!ok || v != 42) return 0;
    h = mem::fnv1a_u64(h, v);

    // 2. SKI identity & reversal: S K K 19 -> 19
    uint c19 = term::mk_church_nat(19);
    uint skk = term::mk_app(term::mk_app2(lib.s, lib.k, lib.k), c19);
    v = krivine::read_church_nat({ skk, krivine::ENV_NIL }, 100, &ok);
    if (!ok || v != 19) return 0;
    h = mem::fnv1a_u64(h, v);

    // 3. Church arithmetic: exp(3, 4) + mul(5, 7) - sub(12, 5) = 81 + 35 - 7 = 109
    uint c3 = term::mk_church_nat(3);
    uint c4 = term::mk_church_nat(4);
    uint c5 = term::mk_church_nat(5);
    uint c7 = term::mk_church_nat(7);
    uint c12 = term::mk_church_nat(12);
    uint expr = term::mk_app2(
        lib.sub,
        term::mk_app2(lib.add, term::mk_app2(lib.exp, c3, c4), term::mk_app2(lib.mul, c5, c7)),
        term::mk_app2(lib.sub, c12, c5)
    );
    v = krivine::read_church_nat({ expr, krivine::ENV_NIL }, 200, &ok);
    if (!ok || v != 109) return 0;
    h = mem::fnv1a_u64(h, v);

    // 4. Y-combinator Factorial: fact = Y (\f.\n. (iszero n) 1 (mul n (f (pred n))))
    // Inside \f.\n: f = var(1), n = var(0)
    uint c1 = term::mk_church_nat(1);
    uint fact_body = term::mk_app2(
        term::mk_app(lib.iszero, term::mk_var(0)),
        c1,
        term::mk_app2(lib.mul, term::mk_var(0), term::mk_app(term::mk_var(1), term::mk_app(lib.pred, term::mk_var(0))))
    );
    uint fact_fn = term::mk_app(lib.y, term::mk_abs(term::mk_abs(fact_body)));
    uint fact5 = term::mk_app(fact_fn, c5);
    v = krivine::read_church_nat({ fact5, krivine::ENV_NIL }, 300, &ok);
    if (!ok || v != 120) return 0;
    h = mem::fnv1a_u64(h, v);

    // 5. Y-combinator Fibonacci: fib(8) = 21
    // fib = Y (\f.\n. (iszero n) 0 ((iszero (pred n)) 1 (add (f (pred n)) (f (pred (pred n))))))
    uint c0 = term::mk_church_nat(0);
    uint c8 = term::mk_church_nat(8);
    uint pn = term::mk_app(lib.pred, term::mk_var(0));
    uint ppn = term::mk_app(lib.pred, pn);
    uint fib_rec = term::mk_app2(
        lib.add,
        term::mk_app(term::mk_var(1), pn),
        term::mk_app(term::mk_var(1), ppn)
    );
    uint fib_nz = term::mk_app2(term::mk_app(lib.iszero, pn), c1, fib_rec);
    uint fib_body = term::mk_app2(term::mk_app(lib.iszero, term::mk_var(0)), c0, fib_nz);
    uint fib_fn = term::mk_app(lib.y, term::mk_abs(term::mk_abs(fib_body)));
    v = krivine::read_church_nat({ term::mk_app(fib_fn, c8), krivine::ENV_NIL }, 100, &ok);
    if (!ok || v != 21) return 0;
    h = mem::fnv1a_u64(h, v);

    h = mem::fnv1a_u64(h, krivine::g_steps);
    h = mem::fnv1a_u64(h, (ulong)krivine::g_env_count);
    return h;
}

fn ulong run_infinite_streams_and_nf() {
    term::reset_terms();
    krivine::reset_machine();
    CombLib lib = build_combinators();
    ulong h = 0x517CC1B727220A95;

    // Infinite lazy stream of squares:
    // nats = Y (\g.\n. pair n (g (succ n)))
    // Inside \g.\n: g = var(1), n = var(0)
    uint nats_body = term::mk_app2(
        lib.pair,
        term::mk_var(0),
        term::mk_app(term::mk_var(1), term::mk_app(lib.succ, term::mk_var(0)))
    );
    uint nats = term::mk_app(lib.y, term::mk_abs(term::mk_abs(nats_body)));

    // sum_take = Y (\r.\k.\s. (iszero k) 0 (add (fst s) (r (pred k) (snd s))))
    // Inside \r.\k.\s: r = var(2), k = var(1), s = var(0)
    uint st_body = term::mk_app2(
        term::mk_app(lib.iszero, term::mk_var(1)),
        term::mk_church_nat(0),
        term::mk_app2(
            lib.add,
            term::mk_app(lib.fst, term::mk_var(0)),
            term::mk_app2(
                term::mk_var(2),
                term::mk_app(lib.pred, term::mk_var(1)),
                term::mk_app(lib.snd, term::mk_var(0))
            )
        )
    );
    uint sum_take = term::mk_app(lib.y, term::mk_abs(term::mk_abs(term::mk_abs(st_body))));

    // Sum first 7 elements of nats(3): 3+4+5+6+7+8+9 = 42
    uint stream3 = term::mk_app(nats, term::mk_church_nat(3));
    uint sum7 = term::mk_app2(sum_take, term::mk_church_nat(7), stream3);
    bool ok = false;
    uint v = krivine::read_church_nat({ sum7, krivine::ENV_NIL }, 200, &ok);
    if (!ok || v != 42) return 0;
    h = mem::fnv1a_u64(h, v);

    // Lazy stream map: smap = Y (\m.\f.\s. pair (f (fst s)) (m f (snd s)))
    // Inside \m.\f.\s: m = var(2), f = var(1), s = var(0)
    uint smap_body = term::mk_app2(
        lib.pair,
        term::mk_app(term::mk_var(1), term::mk_app(lib.fst, term::mk_var(0))),
        term::mk_app2(term::mk_var(2), term::mk_var(1), term::mk_app(lib.snd, term::mk_var(0)))
    );
    uint smap = term::mk_app(lib.y, term::mk_abs(term::mk_abs(term::mk_abs(smap_body))));

    // square = \x. mul x x
    uint sq = term::mk_abs(term::mk_app2(lib.mul, term::mk_var(0), term::mk_var(0)));
    uint sq_stream = term::mk_app2(smap, sq, term::mk_app(nats, term::mk_church_nat(1)));
    // Sum first 5 squares starting at 1: 1 + 4 + 9 + 16 + 25 = 55
    uint sum_sq = term::mk_app2(sum_take, term::mk_church_nat(5), sq_stream);
    v = krivine::read_church_nat({ sum_sq, krivine::ENV_NIL }, 200, &ok);
    if (!ok || v != 55) return 0;
    h = mem::fnv1a_u64(h, v);

    // Full beta-normal-form equivalence check: S (K (S I)) K == \x.\y. y x
    uint rev_comb = term::mk_app2(lib.s, term::mk_app(lib.k, term::mk_app(lib.s, lib.id)), lib.k);
    uint rev_lam  = term::mk_abs(term::mk_abs(term::mk_app(term::mk_var(0), term::mk_var(1))));
    ulong h1 = krivine::hash_normal_form({ rev_comb, krivine::ENV_NIL }, 0, 16);
    ulong h2 = krivine::hash_normal_form({ rev_lam, krivine::ENV_NIL }, 0, 16);
    if (h1 != h2) return 0;
    h = mem::fnv1a_u64(h, h1);

    // Church boolean check: iszero(sub(5, 5)) == true, iszero(sub(5, 4)) == false
    uint b1 = term::mk_app(lib.iszero, term::mk_app2(lib.sub, term::mk_church_nat(5), term::mk_church_nat(5)));
    uint b2 = term::mk_app(lib.iszero, term::mk_app2(lib.sub, term::mk_church_nat(5), term::mk_church_nat(4)));
    if (krivine::read_church_bool({ b1, krivine::ENV_NIL }) != 1) return 0;
    if (krivine::read_church_bool({ b2, krivine::ENV_NIL }) != 0) return 0;

    h = mem::fnv1a_u64(h, krivine::g_steps);
    h = mem::fnv1a_u64(h, (ulong)krivine::g_env_count);
    return h;
}
