#include <stdint.h>
#include "glorp_shim.h"
#define XXH_STATIC_LINKING_ONLY
#include "xxhash.h"

#include "arena.hpp"
#include "sexpr.hpp"
#include "cps.hpp"
#include "closure.hpp"
#include "wasm_asm.hpp"
#include "cps_vm.hpp"
#include "programs.hpp"

// Freestanding operator new/delete forwarding to resettable glorp_shim heap
void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }

extern "C" __attribute__((visibility("default"))) uint64_t benchmark() {
    glorp_heap_reset();

    XXH64_state_t state;
    XXH64_state_t *h = &state;
    XXH64_reset(h, 0x243f6a8885a308d3ULL);

    for (uint32_t i = 0; i < scm::SCHEME_SUITE_LEN; i++) {
        const scm::SchemeCase &sc = scm::SCHEME_SUITE[i];
        scm::SymTable syms;
        syms.init();

        // 1. Lex & parse R5RS Scheme S-expressions
        scm::Vec<scm::Token> toks = scm::lex_scheme(sc.source, syms);
        scm::Vec<scm::SExpr *> forms = scm::parse_scheme(toks, syms);

        // 2. Macro-expand derived forms (let, named-let, let*, letrec, cond, and, or, call/cc)
        scm::CoreExpr *core = scm::expand_program(forms, syms);

        // 3. Full CPS conversion + CPS optimization pass
        scm::CpsExpr *cps = scm::cps_convert(core, syms);
        scm::CpsStats cps_stats{};
        cps = scm::cps_optimize(cps, cps_stats);

        // 4. Flat WasmGC closure conversion & hoisting
        scm::FlatModule flat = scm::closure_convert_cps(cps);

        // 5. Assemble Wasm 3.0 GC + `return_call` / `return_call_ref` `.wasm` binary + verify framing
        scm::WasmAsmArtifact wasm = scm::assemble_wasmgc_tailcall(flat);

        // 6. Execute on guaranteed-tail-call (`[[clang::musttail]]`) CPS closure machine
        scm::VmResult vm = scm::run_cps_tailcall_vm(flat);

        // Hash all compiler artifacts & verified runtime results via vendored xxHash
        XXH64_update(h, sc.name, strlen(sc.name));
        XXH64_update(h, wasm.bytes.data, wasm.bytes.len);

        uint64_t summary[12] = {
            static_cast<uint64_t>(cps_stats.nodes),
            static_cast<uint64_t>(cps_stats.lambdas),
            static_cast<uint64_t>(cps_stats.folded_prims),
            static_cast<uint64_t>(cps_stats.beta_reduced),
            static_cast<uint64_t>(wasm.rec_types),
            static_cast<uint64_t>(wasm.func_count),
            static_cast<uint64_t>(wasm.return_call_ops),
            static_cast<uint64_t>(wasm.return_call_ref_ops),
            static_cast<uint64_t>(wasm.gc_struct_ops),
            static_cast<uint64_t>(wasm.sections_verified),
            static_cast<uint64_t>(static_cast<int64_t>(vm.value)),
            vm.tail_calls ^ (vm.closure_allocs << 17) ^ (vm.pair_allocs << 33) ^ vm.prim_steps,
        };
        XXH64_update(h, summary, sizeof(summary));
    }

    return XXH64_digest(h);
}
