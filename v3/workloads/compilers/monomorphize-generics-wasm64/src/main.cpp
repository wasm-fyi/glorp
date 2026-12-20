#include <stddef.h>
#include <stdint.h>
#include "glorp_shim.h"
#include "mono.hpp"
#include "types.hpp"

void *operator new(size_t s) { return glorp_malloc(s); }
void *operator new[](size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }
void operator delete[](void *p) noexcept { glorp_free(p); }
void operator delete[](void *p, size_t) noexcept { glorp_free(p); }

namespace {

using namespace mono;

bool verify_kats() {
    TypeArena arena;
    arena.init();

    uint32_t t_i32 = arena.prim(PrimKind::I32);
    uint32_t t_i64 = arena.prim(PrimKind::I64);
    uint32_t t_f64 = arena.prim(PrimKind::F64);
    uint32_t t_bool = arena.prim(PrimKind::BOOL);
    uint32_t v0 = arena.var(0);
    uint32_t v1 = arena.var(1);

    // Struct Pair<A, B> { first: A, second: B }
    StructDef pair_def{};
    pair_def.name_tag = 0x50414952ULL;
    pair_def.num_type_params = 2;
    pair_def.num_fields = 2;
    pair_def.field_types[0] = v0;
    pair_def.field_types[1] = v1;
    uint16_t s_pair = arena.add_struct_def(pair_def);

    // Struct Box<T> { val: T, tag: bool }
    StructDef box_def{};
    box_def.name_tag = 0x424f5800ULL;
    box_def.num_type_params = 1;
    box_def.num_fields = 2;
    box_def.field_types[0] = v0;
    box_def.field_types[1] = t_bool;
    uint16_t s_box = arena.add_struct_def(box_def);

    // Struct Vec<T> { ptr: ptr, len: i64, cap: i64, sample: T }
    StructDef vec_def{};
    vec_def.name_tag = 0x56454300ULL;
    vec_def.num_type_params = 1;
    vec_def.num_fields = 4;
    vec_def.field_types[0] = arena.prim(PrimKind::PTR);
    vec_def.field_types[1] = t_i64;
    vec_def.field_types[2] = t_i64;
    vec_def.field_types[3] = v0;
    uint16_t s_vec = arena.add_struct_def(vec_def);

    // Verify Pair<bool, i64> layout: bool(1) + pad(7) + i64(8) = 16 bytes
    uint32_t pair_args[2] = {t_bool, t_i64};
    uint32_t conc_pair = arena.mk_struct(s_pair, pair_args, 2);
    TypeLayout pl = arena.compute_layout(conc_pair);
    if (pl.size != 16 || pl.align != 8 || pl.field_offsets[1] != 8) {
        return false;
    }

    MonoEngine eng;
    eng.init(&arena);

    // fn0: swap<T>(Pair<T, T>) -> Pair<T, T>
    GenericFn fn_swap{};
    uint32_t v0_pair_args[2] = {v0, v0};
    fn_swap.num_type_params = 1;
    fn_swap.param_type = arena.mk_struct(s_pair, v0_pair_args, 2);
    fn_swap.ret_type = fn_swap.param_type;
    fn_swap.num_calls = 0;
    uint16_t id_swap = eng.add_fn(fn_swap);

    // fn1: sort<T>(Vec<T>) -> T  -- recursive qsort<T> -> qsort<T>, plus swap<T>
    GenericFn fn_sort{};
    fn_sort.num_type_params = 1;
    fn_sort.param_type = arena.mk_struct(s_vec, &v0, 1);
    fn_sort.ret_type = v0;
    fn_sort.num_calls = 2;
    fn_sort.calls[0] = CallSite{0, 1, {v0}}; // placeholder, update below
    fn_sort.calls[1] = CallSite{id_swap, 1, {v0}};
    uint16_t id_sort = eng.add_fn(fn_sort);

    // fn2: pipeline<A, B>(Pair<A, B>) -> Vec<Pair<A, B>> calls sort<Pair<A, B>> and sort<A>
    GenericFn fn_pipe{};
    uint32_t vab_args[2] = {v0, v1};
    uint32_t pair_ab = arena.mk_struct(s_pair, vab_args, 2);
    fn_pipe.num_type_params = 2;
    fn_pipe.param_type = pair_ab;
    fn_pipe.ret_type = arena.mk_struct(s_vec, &pair_ab, 1);
    fn_pipe.num_calls = 2;
    fn_pipe.calls[0] = CallSite{id_sort, 1, {pair_ab}};
    fn_pipe.calls[1] = CallSite{id_sort, 1, {v0}};
    uint16_t id_pipe = eng.add_fn(fn_pipe);

    // Update self-recursion on id_sort via re-adding? Let's build a clean engine test:
    MonoEngine eng2;
    eng2.init(&arena);
    eng2.add_fn(fn_swap);
    fn_sort.calls[0] = CallSite{id_sort, 1, {v0}};
    eng2.add_fn(fn_sort);
    eng2.add_fn(fn_pipe);

    uint32_t root_args[2] = {t_i32, t_f64};
    MonoResult r1 = eng2.monomorphize_from(id_pipe, root_args, 2);
    // Instances: pipe<i32,f64>, sort<Pair<i32,f64>>, sort<i32>, swap<Pair<i32,f64>>, swap<i32> => 5 instances!
    if (r1.status != MonoStatus::OK || r1.num_instances != 5) {
        return false;
    }

    // Polymorphic recursion cycle test: poly<T> calls poly<Box<T>> -> MUST reject!
    GenericFn fn_poly{};
    fn_poly.num_type_params = 1;
    fn_poly.param_type = v0;
    fn_poly.ret_type = t_i32;
    fn_poly.num_calls = 1;
    uint16_t id_poly = eng2.add_fn(fn_poly);
    // Set self-call to poly<Box<T>>
    MonoEngine eng3;
    eng3.init(&arena);
    GenericFn fn_poly_real{};
    fn_poly_real.num_type_params = 1;
    fn_poly_real.param_type = v0;
    fn_poly_real.ret_type = t_i32;
    fn_poly_real.num_calls = 1;
    fn_poly_real.calls[0] = CallSite{0, 1, {arena.mk_struct(s_box, &v0, 1)}};
    uint16_t id_poly_real = eng3.add_fn(fn_poly_real);
    MonoResult r2 = eng3.monomorphize_from(id_poly_real, &t_i32, 1);
    if (r2.status != MonoStatus::POLYMORPHIC_RECURSION) {
        return false;
    }
    (void)id_poly;
    return true;
}

uint64_t run_program_suite(uint32_t seed) {
    TypeArena arena;
    arena.init();

    uint32_t prims[6] = {
        arena.prim(PrimKind::BOOL),
        arena.prim(PrimKind::I32),
        arena.prim(PrimKind::I64),
        arena.prim(PrimKind::F32),
        arena.prim(PrimKind::F64),
        arena.prim(PrimKind::PTR),
    };
    uint32_t v0 = arena.var(0);
    uint32_t v1 = arena.var(1);
    uint32_t v2 = arena.var(2);

    // Define 6 generic structs: Option<T>, Pair<A,B>, Triple<A,B,C>, Vec<T>, Map<K,V>, Ring<T>
    StructDef defs[6]{};
    defs[0] = StructDef{0x1001, 1, 2, {prims[0], v0}}; // Option<T>
    defs[1] = StructDef{0x1002, 2, 2, {v0, v1}};       // Pair<A, B>
    defs[2] = StructDef{0x1003, 3, 3, {v0, v1, v2}};   // Triple<A, B, C>
    defs[3] = StructDef{0x1004, 1, 3, {prims[5], prims[2], v0}}; // Vec<T>
    uint16_t s_ids[6];
    for (int i = 0; i < 4; ++i) {
        s_ids[i] = arena.add_struct_def(defs[i]);
    }
    uint32_t map_kv[2] = {v0, v1};
    defs[4] = StructDef{0x1005, 2, 3, {prims[5], arena.mk_struct(s_ids[1], map_kv, 2), prims[2]}}; // Map<K,V>
    defs[5] = StructDef{0x1006, 1, 2, {arena.mk_array(v0, 8), prims[1]}}; // Ring<T>
    s_ids[4] = arena.add_struct_def(defs[4]);
    s_ids[5] = arena.add_struct_def(defs[5]);

    MonoEngine eng;
    eng.init(&arena);

    uint64_t rng = 0x9e3779b97f4a7c15ULL ^ seed;
    // Build a 24-function DAG of generic polymorphic functions (bounded acyclic + safe monomorphic self-rec)
    for (uint16_t fid = 0; fid < 24; ++fid) {
        GenericFn fn{};
        fn.num_type_params = (fid % 3 == 0) ? 3 : ((fid % 2 == 0) ? 2 : 1);
        uint32_t pair01[2] = {v0, (fn.num_type_params >= 2) ? v1 : v0};
        uint32_t ptype = arena.mk_struct(s_ids[1], pair01, 2);
        fn.param_type = (fid & 1) ? arena.mk_struct(s_ids[3], &v0, 1) : ptype;
        fn.ret_type = arena.mk_struct(s_ids[0], &ptype, 1);

        if (fid > 0) {
            uint8_t ncalls = 2 + static_cast<uint8_t>(glorp_splitmix64(&rng) % 4);
            fn.num_calls = ncalls;
            for (uint8_t c = 0; c < ncalls; ++c) {
                uint16_t callee = static_cast<uint16_t>(glorp_splitmix64(&rng) % fid);
                // Safe self-recursion with identical type vars occasionally
                if (c == 0 && (fid % 5 == 0)) callee = fid;
                CallSite &cs = fn.calls[c];
                cs.callee_fn_id = callee;
                uint8_t c_params = (callee % 3 == 0) ? 3 : ((callee % 2 == 0) ? 2 : 1);
                cs.num_type_args = c_params;
                for (uint8_t a = 0; a < c_params; ++a) {
                    uint64_t r = glorp_splitmix64(&rng);
                    uint32_t base_v = (a < fn.num_type_params) ? arena.var(a) : v0;
                    if (callee == fid) {
                        cs.type_args[a] = base_v;
                    } else if ((r & 7) == 0) {
                        cs.type_args[a] = arena.mk_struct(s_ids[0], &base_v, 1);
                    } else if ((r & 7) == 1 && fn.num_type_params >= 2) {
                        uint32_t p_args[2] = {base_v, v1};
                        cs.type_args[a] = arena.mk_struct(s_ids[1], p_args, 2);
                    } else if ((r & 7) == 2) {
                        cs.type_args[a] = prims[r % 6];
                    } else {
                        cs.type_args[a] = base_v;
                    }
                }
            }
        }
        eng.add_fn(fn);
    }

    uint64_t acc = 14695981039346656037ULL;
    for (uint32_t r = 0; r < 6; ++r) {
        uint32_t root_args[3] = {
            prims[(seed + r) % 6],
            prims[(seed + r * 2 + 1) % 6],
            prims[(seed + r * 3 + 2) % 6],
        };
        uint16_t entry = static_cast<uint16_t>(23 - (r % 4));
        uint8_t nargs = (entry % 3 == 0) ? 3 : ((entry % 2 == 0) ? 2 : 1);
        MonoResult res = eng.monomorphize_from(entry, root_args, nargs);
        if (res.status != MonoStatus::OK) {
            return 0xDEAD0000ULL | static_cast<uint64_t>(res.status);
        }
        acc ^= res.digest;
        acc = glorp_fnv1a64_u64(acc, res.num_instances);
        acc = glorp_fnv1a64_u64(acc, res.total_call_edges);
    }
    return acc;
}

}  // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    if (!verify_kats()) {
        return 0xDEAD0001ULL;
    }

    uint64_t acc = 14695981039346656037ULL;
    for (uint32_t suite = 0; suite < 4; ++suite) {
        uint64_t r = run_program_suite(suite * 131 + 17);
        if ((r >> 32) == 0xDEAD) return r;
        acc = glorp_fnv1a64_u64(acc, r);
    }
    return acc;
}
