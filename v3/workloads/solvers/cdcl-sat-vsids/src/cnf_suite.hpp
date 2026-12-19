#pragma once
#include <stdint.h>
#include "types.hpp"
#include "vec.hpp"

namespace sat {

struct CnfInstance {
    uint32_t num_vars = 0;
    Status expected = Status::Unknown;
    Vec<Vec<Lit>> clauses;

    void reset(uint32_t nv, Status exp) {
        num_vars = nv;
        expected = exp;
        clauses.clear();
    }

    void add(Lit a) {
        Vec<Lit> cl;
        cl.push(a);
        clauses.push(static_cast<Vec<Lit>&&>(cl));
    }

    void add(Lit a, Lit b) {
        Vec<Lit> cl;
        cl.push(a);
        cl.push(b);
        clauses.push(static_cast<Vec<Lit>&&>(cl));
    }

    void add(Lit a, Lit b, Lit c) {
        Vec<Lit> cl;
        cl.push(a);
        cl.push(b);
        cl.push(c);
        clauses.push(static_cast<Vec<Lit>&&>(cl));
    }

    void add(Lit a, Lit b, Lit c, Lit d) {
        Vec<Lit> cl;
        cl.push(a);
        cl.push(b);
        cl.push(c);
        cl.push(d);
        clauses.push(static_cast<Vec<Lit>&&>(cl));
    }

    void add_vec(Vec<Lit>&& cl) {
        clauses.push(static_cast<Vec<Lit>&&>(cl));
    }
};

// Industrial & combinatorial CNF benchmark generators (deterministic)
void gen_pigeonhole(CnfInstance& out, uint32_t pigeons, uint32_t holes);
void gen_tseitin_torus(CnfInstance& out, uint32_t rows, uint32_t cols, bool odd_charge, uint64_t seed);
void gen_graph_k_coloring(CnfInstance& out, uint32_t n, uint32_t k, bool inject_clique, uint64_t seed);
void gen_adder_miter(CnfInstance& out, uint32_t bits, bool inject_bug);
void gen_multiplier_factor(CnfInstance& out, uint32_t bits, uint32_t target_product);
void gen_random_3sat(CnfInstance& out, uint32_t nvars, uint32_t nclauses, uint64_t seed);
void gen_nqueens(CnfInstance& out, uint32_t n);
void gen_latin_square(CnfInstance& out, uint32_t n, uint64_t seed);

} // namespace sat
