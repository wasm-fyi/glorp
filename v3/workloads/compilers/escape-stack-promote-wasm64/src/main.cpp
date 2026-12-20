#include "glorp_shim.h"
#include "ir.hpp"
#include "conn_graph.hpp"

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }

namespace {

escape::Procedure synthesize_procedure(int32_t kind, uint64_t seed) {
    escape::Procedure p{};
    p.num_vars = 28;
    p.num_args = 2;
    uint64_t rng = seed;

    // v2..v7: mix of local allocations
    p.emit(escape::OpCode::Alloc, 2, -1, -1, 0, 2); // non-escaping point
    p.emit(escape::OpCode::Alloc, 3, -1, -1, 0, 4); // escapes via global
    p.emit(escape::OpCode::Alloc, 4, -1, -1, 0, 8); // large non-escaping -> StackAlloc
    p.emit(escape::OpCode::Alloc, 5, -1, -1, 0, 2); // passed to CallPure -> ArgEscape
    p.emit(escape::OpCode::Alloc, 6, -1, -1, 0, 3); // stored into v3.f0 -> transitive GlobalEscape!
    p.emit(escape::OpCode::Alloc, 7, -1, -1, 0, 2); // merged in Phi -> StackAlloc (aliased NoEscape)

    p.emit(escape::OpCode::Copy, 8, 2, -1, 0, 0);
    p.emit(escape::OpCode::FieldStore, -1, 8, 0, 0, 0);
    p.emit(escape::OpCode::FieldLoad, 9, 2, -1, 0, 0);

    // Transitive global escape: v3.f0 = v6; global = v3
    p.emit(escape::OpCode::FieldStore, -1, 3, 6, 0, 0);
    p.emit(escape::OpCode::GlobalStore, -1, 3, -1, 0, 0);

    // ArgEscape via CallPure
    p.emit(escape::OpCode::CallPure, 10, 5, -1, 0, 0);

    // Phi merge over non-escaping allocations (v7 and v4)
    p.emit(escape::OpCode::Phi, 11, 7, 4, 0, 0);
    p.emit(escape::OpCode::FieldStore, -1, 11, 9, 1, 0);

    // Additional synthetic chains parameterized by kind & rng
    int32_t next_v = 12;
    for (int32_t step = 0; step < 8; step++) {
        uint64_t r = glorp_splitmix64(&rng);
        int32_t v_obj = next_v++;
        int32_t words = ((r & 3) == 0) ? 6 : 2;
        p.emit(escape::OpCode::Alloc, v_obj, -1, -1, 0, words);
        int32_t mode = static_cast<int32_t>((r >> 4) % 4);
        if (mode == 0 && (kind & 1) == 0) {
            p.emit(escape::OpCode::ReturnPtr, -1, v_obj, -1, 0, 0);
        } else if (mode == 1) {
            p.emit(escape::OpCode::CallEscape, -1, v_obj, -1, 0, 0);
        } else if (mode == 2) {
            int32_t tmp = next_v++;
            p.emit(escape::OpCode::Copy, tmp, v_obj, -1, 0, 0);
            p.emit(escape::OpCode::FieldStore, -1, tmp, 0, static_cast<int32_t>(r & 3), 0);
        } else {
            p.emit(escape::OpCode::FieldStore, -1, v_obj, 2, 0, 0);
        }
        if (next_v >= 26) break;
    }

    return p;
}

} // namespace

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    uint64_t h = glorp_fnv1a64_init();
    auto *cg = new escape::ConnectionGraph();

    for (int32_t i = 0; i < 32; i++) {
        escape::Procedure proc = synthesize_procedure(i, 0x9e3779b97f4a7c15ULL ^ static_cast<uint64_t>(i * 131));
        cg->build(proc);
        cg->solve_escape();
        escape::EscapeStats st = cg->promote_and_scalar_replace(proc);

        if (st.total_allocs == 0) __builtin_trap();
        if (st.no_escape_stack + st.scalar_replaced + st.arg_escape + st.global_escape != st.total_allocs) {
            __builtin_trap();
        }

        h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(cg->node_count()));
        h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(st.total_allocs));
        h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(st.scalar_replaced));
        h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(st.no_escape_stack));
        h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(st.arg_escape));
        h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(st.global_escape));

        for (int32_t j = 0; j < proc.num_insts; j++) {
            h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(proc.insts[j].op));
            h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(proc.insts[j].inferred_escape));
        }
    }

    delete cg;
    return h;
}
