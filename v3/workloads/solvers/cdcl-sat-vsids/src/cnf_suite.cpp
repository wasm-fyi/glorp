#include "cnf_suite.hpp"
#include "glorp_shim.h"

namespace sat {

namespace {

inline Lit pos(Var v) { return Lit::make(v, false); }
inline Lit neg(Var v) { return Lit::make(v, true); }

// Tseitin gates for hardware verification & multiplier bit-blasting
void add_and_gate(CnfInstance& cnf, Var out, Lit a, Lit b) {
    // out <-> (a & b)
    cnf.add(~a, ~b, pos(out));
    cnf.add(a, neg(out));
    cnf.add(b, neg(out));
}

void add_or_gate(CnfInstance& cnf, Var out, Lit a, Lit b) {
    // out <-> (a | b)
    cnf.add(a, b, neg(out));
    cnf.add(~a, pos(out));
    cnf.add(~b, pos(out));
}

void add_xor2_gate(CnfInstance& cnf, Var out, Lit a, Lit b) {
    // out <-> (a ^ b)
    cnf.add(~a, ~b, neg(out));
    cnf.add(a, b, neg(out));
    cnf.add(a, ~b, pos(out));
    cnf.add(~a, b, pos(out));
}

void add_full_adder(CnfInstance& cnf, Var& next_var, Lit a, Lit b, Lit cin, Var& sum, Var& cout) {
    Var ab_xor = next_var++;
    add_xor2_gate(cnf, ab_xor, a, b);
    sum = next_var++;
    add_xor2_gate(cnf, sum, pos(ab_xor), cin);

    Var ab_and = next_var++;
    add_and_gate(cnf, ab_and, a, b);
    Var c_and = next_var++;
    add_and_gate(cnf, c_and, pos(ab_xor), cin);
    cout = next_var++;
    add_or_gate(cnf, cout, pos(ab_and), pos(c_and));
}

// Encode exact parity: (x0 ^ x1 ^ ... ^ x_{k-1}) == target_parity
void add_xor_parity(CnfInstance& cnf, const Lit* xs, uint32_t k, bool target_odd) {
    uint32_t total = 1u << k;
    for (uint32_t mask = 0u; mask < total; ++mask) {
        uint32_t ones = static_cast<uint32_t>(__builtin_popcount(mask));
        bool mask_odd = (ones & 1u) != 0u;
        // Forbid assignments whose parity differs from target_odd
        if (mask_odd != target_odd) {
            Vec<Lit> cl;
            for (uint32_t i = 0; i < k; ++i) {
                bool bit_is_one = ((mask >> i) & 1u) != 0u;
                cl.push(bit_is_one ? ~xs[i] : xs[i]);
            }
            cnf.add_vec(static_cast<Vec<Lit>&&>(cl));
        }
    }
}

} // namespace

// 1. Pigeonhole Principle PHP(pigeons, holes) -> UNSAT when pigeons > holes
void gen_pigeonhole(CnfInstance& out, uint32_t pigeons, uint32_t holes) {
    out.reset(pigeons * holes, pigeons > holes ? Status::Unsat : Status::Sat);
    auto var_of = [holes](uint32_t p, uint32_t h) -> Var {
        return static_cast<Var>(p * holes + h);
    };

    // Every pigeon in at least one hole
    for (uint32_t p = 0; p < pigeons; ++p) {
        Vec<Lit> cl;
        for (uint32_t h = 0; h < holes; ++h) cl.push(pos(var_of(p, h)));
        out.add_vec(static_cast<Vec<Lit>&&>(cl));
    }
    // No two pigeons share a hole
    for (uint32_t h = 0; h < holes; ++h) {
        for (uint32_t p1 = 0; p1 < pigeons; ++p1) {
            for (uint32_t p2 = p1 + 1u; p2 < pigeons; ++p2) {
                out.add(neg(var_of(p1, h)), neg(var_of(p2, h)));
            }
        }
    }
}

// 2. Tseitin Parity Formulas on an R x C Torus Grid (4-regular graph)
// Each edge is a variable; each vertex enforces XOR of its 4 incident edges == charge(v).
// Sum of all charges odd => UNSAT; even => SAT.
void gen_tseitin_torus(CnfInstance& out, uint32_t rows, uint32_t cols, bool odd_charge, uint64_t seed) {
    uint32_t nverts = rows * cols;
    uint32_t nh_edges = rows * cols;
    uint32_t nv_edges = rows * cols;
    out.reset(nh_edges + nv_edges, odd_charge ? Status::Unsat : Status::Sat);

    auto h_edge = [cols](uint32_t r, uint32_t c) -> Var {
        return static_cast<Var>(r * cols + c);
    };
    auto v_edge = [cols, nh_edges](uint32_t r, uint32_t c) -> Var {
        return static_cast<Var>(nh_edges + r * cols + c);
    };

    uint64_t rng = seed;
    uint32_t parity_sum = 0u;
    Vec<uint8_t> charge(nverts, 0u);
    for (uint32_t v = 0; v < nverts; ++v) {
        uint8_t ch = static_cast<uint8_t>(glorp_splitmix64(&rng) & 1u);
        charge[v] = ch;
        parity_sum ^= ch;
    }
    if ((parity_sum != 0u) != odd_charge) {
        charge[nverts - 1u] ^= 1u;
    }

    for (uint32_t r = 0; r < rows; ++r) {
        for (uint32_t c = 0; c < cols; ++c) {
            uint32_t r_prev = (r + rows - 1u) % rows;
            uint32_t c_prev = (c + cols - 1u) % cols;
            Lit inc[4] = {
                pos(h_edge(r, c)),
                pos(h_edge(r, c_prev)),
                pos(v_edge(r, c)),
                pos(v_edge(r_prev, c))
            };
            add_xor_parity(out, inc, 4u, charge[r * cols + c] != 0u);
        }
    }
}

// 3. Graph k-Coloring on structured circulant + deterministic random edges
void gen_graph_k_coloring(CnfInstance& out, uint32_t n, uint32_t k, bool inject_clique, uint64_t seed) {
    out.reset(n * k, inject_clique ? Status::Unsat : Status::Sat);
    auto col_var = [k](uint32_t v, uint32_t c) -> Var {
        return static_cast<Var>(v * k + c);
    };

    // At least one color per vertex & at most one color per vertex
    for (uint32_t v = 0; v < n; ++v) {
        Vec<Lit> cl;
        for (uint32_t c = 0; c < k; ++c) cl.push(pos(col_var(v, c)));
        out.add_vec(static_cast<Vec<Lit>&&>(cl));
        for (uint32_t c1 = 0; c1 < k; ++c1) {
            for (uint32_t c2 = c1 + 1u; c2 < k; ++c2) {
                out.add(neg(col_var(v, c1)), neg(col_var(v, c2)));
            }
        }
    }

    // Generate deterministic hidden coloring if !inject_clique so SAT is guaranteed
    uint64_t rng = seed;
    Vec<uint32_t> hidden(n, 0u);
    for (uint32_t v = 0; v < n; ++v) {
        hidden[v] = static_cast<uint32_t>(glorp_splitmix64(&rng) % k);
    }

    auto add_edge = [&](uint32_t u, uint32_t v) {
        for (uint32_t c = 0; c < k; ++c) {
            out.add(neg(col_var(u, c)), neg(col_var(v, c)));
        }
    };

    // Dense structured edges respecting hidden coloring
    for (uint32_t u = 0; u < n; ++u) {
        for (uint32_t v = u + 1u; v < n; ++v) {
            bool compat = (hidden[u] != hidden[v]);
            uint64_t r = glorp_splitmix64(&rng) % 100u;
            if (compat && r < 48u) {
                add_edge(u, v);
            }
        }
    }

    // If UNSAT requested, embed a (k+1)-clique on vertices [3 .. 3+k]
    if (inject_clique && n >= k + 4u) {
        for (uint32_t u = 3u; u < 3u + k + 1u; ++u) {
            for (uint32_t v = u + 1u; v < 3u + k + 1u; ++v) {
                add_edge(u, v);
            }
        }
    }
}

// 4. Hardware Formal Equivalence Checking Miter:
// Ripple-Carry Adder vs Carry-Lookahead Adder (bits-wide)
// Miter asserts outputs differ => UNSAT proves equivalence; with injected bug => SAT finds counterexample!
void gen_adder_miter(CnfInstance& out, uint32_t bits, bool inject_bug) {
    out.reset(0u, inject_bug ? Status::Sat : Status::Unsat);
    Var nv = 0;

    Vec<Var> a(bits), b(bits);
    for (uint32_t i = 0; i < bits; ++i) a[i] = nv++;
    for (uint32_t i = 0; i < bits; ++i) b[i] = nv++;
    Var cin0 = nv++;

    // Circuit 1: Ripple-Carry Adder
    Vec<Var> sum_rc(bits);
    Lit c_rc = pos(cin0);
    for (uint32_t i = 0; i < bits; ++i) {
        Var s = 0, co = 0;
        add_full_adder(out, nv, pos(a[i]), pos(b[i]), c_rc, s, co);
        sum_rc[i] = s;
        c_rc = pos(co);
    }
    Var cout_rc = c_rc.var();

    // Circuit 2: Carry-Lookahead Adder (propagate P_i = A_i ^ B_i, generate G_i = A_i & B_i)
    Vec<Var> p_sig(bits), g_sig(bits), c_cla(bits + 1u), sum_cla(bits);
    c_cla[0] = cin0;
    for (uint32_t i = 0; i < bits; ++i) {
        p_sig[i] = nv++;
        g_sig[i] = nv++;
        add_xor2_gate(out, p_sig[i], pos(a[i]), pos(b[i]));
        add_and_gate(out, g_sig[i], pos(a[i]), pos(b[i]));
    }

    for (uint32_t i = 0; i < bits; ++i) {
        // Explicit lookahead carry expansion: C_{i+1} = G_i | (P_i & G_{i-1}) | ... | (P_i&..&P_0 & C_0)
        // Build recursively in balanced form
        Var cur = g_sig[i];
        Var p_chain = p_sig[i];
        for (int32_t j = static_cast<int32_t>(i) - 1; j >= 0; --j) {
            Var term = nv++;
            add_and_gate(out, term, pos(p_chain), pos(g_sig[static_cast<uint32_t>(j)]));
            Var next_cur = nv++;
            add_or_gate(out, next_cur, pos(cur), pos(term));
            cur = next_cur;

            Var next_chain = nv++;
            add_and_gate(out, next_chain, pos(p_chain), pos(p_sig[static_cast<uint32_t>(j)]));
            p_chain = next_chain;
        }
        Var cin_term = nv++;
        add_and_gate(out, cin_term, pos(p_chain), pos(cin0));
        Var ci_next = nv++;
        add_or_gate(out, ci_next, pos(cur), pos(cin_term));
        c_cla[i + 1u] = ci_next;

        sum_cla[i] = nv++;
        if (inject_bug && i == bits - 2u) {
            // Subtle single-gate bug: invert carry into bit (bits-2)
            add_xor2_gate(out, sum_cla[i], pos(p_sig[i]), neg(c_cla[i]));
        } else {
            add_xor2_gate(out, sum_cla[i], pos(p_sig[i]), pos(c_cla[i]));
        }
    }

    // Miter comparator: assert OR_i (sum_rc[i] ^ sum_cla[i]) | (cout_rc ^ c_cla[bits])
    Vec<Lit> diff_lits;
    for (uint32_t i = 0; i < bits; ++i) {
        Var d = nv++;
        add_xor2_gate(out, d, pos(sum_rc[i]), pos(sum_cla[i]));
        diff_lits.push(pos(d));
    }
    Var dc = nv++;
    add_xor2_gate(out, dc, pos(cout_rc), pos(c_cla[bits]));
    diff_lits.push(pos(dc));
    out.add_vec(static_cast<Vec<Lit>&&>(diff_lits));

    out.num_vars = static_cast<uint32_t>(nv);
}

// 5. Bit-Blasted Binary Multiplier Inversion (Factorization CNF)
// Finds non-trivial `bits`-bit integers X >= 2, Y >= 2 such that X * Y == target_product.
void gen_multiplier_factor(CnfInstance& out, uint32_t bits, uint32_t target_product) {
    out.reset(0u, Status::Sat);
    Var nv = 0;

    Vec<Var> x(bits), y(bits);
    for (uint32_t i = 0; i < bits; ++i) x[i] = nv++;
    for (uint32_t i = 0; i < bits; ++i) y[i] = nv++;

    // Constant 0 literal via unit clause ~zero_var
    Var zero_v = nv++;
    out.add(neg(zero_v));

    // Exclude trivial factorizations X=0,1 and Y=0,1 (require at least one bit >= 1 set)
    Vec<Lit> x_ge2, y_ge2;
    for (uint32_t i = 1u; i < bits; ++i) {
        x_ge2.push(pos(x[i]));
        y_ge2.push(pos(y[i]));
    }
    out.add_vec(static_cast<Vec<Lit>&&>(x_ge2));
    out.add_vec(static_cast<Vec<Lit>&&>(y_ge2));

    // Accumulate partial products in 2*bits register
    uint32_t pbits = bits * 2u;
    Vec<Lit> acc(pbits, pos(zero_v));

    for (uint32_t j = 0; j < bits; ++j) {
        Lit carry = pos(zero_v);
        for (uint32_t i = 0; i < bits; ++i) {
            Var pp = nv++;
            add_and_gate(out, pp, pos(x[i]), pos(y[j]));
            Var s = 0, co = 0;
            add_full_adder(out, nv, acc[i + j], pos(pp), carry, s, co);
            acc[i + j] = pos(s);
            carry = pos(co);
        }
        // Propagate remaining carry up to top of accumulator
        for (uint32_t k = j + bits; k < pbits; ++k) {
            Var s = 0, co = 0;
            add_full_adder(out, nv, acc[k], pos(zero_v), carry, s, co);
            acc[k] = pos(s);
            carry = pos(co);
        }
    }

    // Clamp output bits to target_product
    for (uint32_t k = 0; k < pbits; ++k) {
        bool bit = ((target_product >> k) & 1u) != 0u;
        out.add(bit ? acc[k] : ~acc[k]);
    }

    out.num_vars = static_cast<uint32_t>(nv);
}

// 6. Phase-transition Random 3-SAT (m/n ~ 4.26)
void gen_random_3sat(CnfInstance& out, uint32_t nvars, uint32_t nclauses, uint64_t seed) {
    out.reset(nvars, Status::Unknown);
    uint64_t rng = seed;
    for (uint32_t c = 0; c < nclauses; ++c) {
        Var v0 = static_cast<Var>(glorp_splitmix64(&rng) % nvars);
        Var v1 = static_cast<Var>(glorp_splitmix64(&rng) % nvars);
        while (v1 == v0) v1 = static_cast<Var>(glorp_splitmix64(&rng) % nvars);
        Var v2 = static_cast<Var>(glorp_splitmix64(&rng) % nvars);
        while (v2 == v0 || v2 == v1) v2 = static_cast<Var>(glorp_splitmix64(&rng) % nvars);

        uint64_t signs = glorp_splitmix64(&rng);
        Lit l0 = Lit::make(v0, (signs & 1u) != 0u);
        Lit l1 = Lit::make(v1, (signs & 2u) != 0u);
        Lit l2 = Lit::make(v2, (signs & 4u) != 0u);
        out.add(l0, l1, l2);
    }
}

// 7. N-Queens CNF encoding
void gen_nqueens(CnfInstance& out, uint32_t n) {
    out.reset(n * n, Status::Sat);
    auto qvar = [n](uint32_t r, uint32_t c) -> Var {
        return static_cast<Var>(r * n + c);
    };

    // Row at-least-one and at-most-one
    for (uint32_t r = 0; r < n; ++r) {
        Vec<Lit> cl;
        for (uint32_t c = 0; c < n; ++c) cl.push(pos(qvar(r, c)));
        out.add_vec(static_cast<Vec<Lit>&&>(cl));
        for (uint32_t c1 = 0; c1 < n; ++c1) {
            for (uint32_t c2 = c1 + 1u; c2 < n; ++c2) {
                out.add(neg(qvar(r, c1)), neg(qvar(r, c2)));
            }
        }
    }
    // Column at-most-one
    for (uint32_t c = 0; c < n; ++c) {
        for (uint32_t r1 = 0; r1 < n; ++r1) {
            for (uint32_t r2 = r1 + 1u; r2 < n; ++r2) {
                out.add(neg(qvar(r1, c)), neg(qvar(r2, c)));
            }
        }
    }
    // Diagonals at-most-one
    for (uint32_t r1 = 0; r1 < n; ++r1) {
        for (uint32_t c1 = 0; c1 < n; ++c1) {
            for (uint32_t r2 = r1 + 1u; r2 < n; ++r2) {
                uint32_t d = r2 - r1;
                if (c1 + d < n) out.add(neg(qvar(r1, c1)), neg(qvar(r2, c1 + d)));
                if (c1 >= d) out.add(neg(qvar(r1, c1)), neg(qvar(r2, c1 - d)));
            }
        }
    }
}

// 8. Latin Square Completion CNF (n x n) with deterministic partial clues
void gen_latin_square(CnfInstance& out, uint32_t n, uint64_t seed) {
    out.reset(n * n * n, Status::Sat);
    auto lvar = [n](uint32_t r, uint32_t c, uint32_t v) -> Var {
        return static_cast<Var>((r * n + c) * n + v);
    };

    // Each cell has exactly one value
    for (uint32_t r = 0; r < n; ++r) {
        for (uint32_t c = 0; c < n; ++c) {
            Vec<Lit> cl;
            for (uint32_t v = 0; v < n; ++v) cl.push(pos(lvar(r, c, v)));
            out.add_vec(static_cast<Vec<Lit>&&>(cl));
            for (uint32_t v1 = 0; v1 < n; ++v1) {
                for (uint32_t v2 = v1 + 1u; v2 < n; ++v2) {
                    out.add(neg(lvar(r, c, v1)), neg(lvar(r, c, v2)));
                }
            }
        }
    }
    // Each row & col has each value at most once
    for (uint32_t i = 0; i < n; ++i) {
        for (uint32_t v = 0; v < n; ++v) {
            for (uint32_t a = 0; a < n; ++a) {
                for (uint32_t b = a + 1u; b < n; ++b) {
                    out.add(neg(lvar(i, a, v)), neg(lvar(i, b, v)));
                    out.add(neg(lvar(a, i, v)), neg(lvar(b, i, v)));
                }
            }
        }
    }

    // Plant partial clues from a permuted cyclic Latin square so satisfiability is guaranteed
    uint64_t rng = seed;
    Vec<uint32_t> rperm(n), cperm(n), vperm(n);
    for (uint32_t i = 0; i < n; ++i) {
        rperm[i] = i;
        cperm[i] = i;
        vperm[i] = i;
    }
    auto shuffle = [&](Vec<uint32_t>& p) {
        for (uint32_t i = n - 1u; i > 0u; --i) {
            uint32_t j = static_cast<uint32_t>(glorp_splitmix64(&rng) % (i + 1u));
            uint32_t t = p[i];
            p[i] = p[j];
            p[j] = t;
        }
    };
    shuffle(rperm);
    shuffle(cperm);
    shuffle(vperm);

    for (uint32_t r = 0; r < n; ++r) {
        for (uint32_t c = 0; c < n; ++c) {
            if ((glorp_splitmix64(&rng) % 100u) < 28u) {
                uint32_t sym = vperm[(rperm[r] + cperm[c]) % n];
                out.add(pos(lvar(r, c, sym)));
            }
        }
    }
}

} // namespace sat
