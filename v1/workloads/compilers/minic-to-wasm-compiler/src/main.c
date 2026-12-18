#include "compiler.h"
#include "xxhash.h"

/*
 * End-to-end Mini-C -> WebAssembly 1.0 MVP compiler benchmark.
 * Compiles all 8 embedded Mini-C programs from source text into valid Wasm 1.0
 * MVP binary modules, validates and executes each emitted .wasm module on our
 * embedded Wasm 1.0 stack-machine interpreter, verifies mathematical results,
 * and computes an XXH3-64 digest over every emitted .wasm binary and trace.
 */
uint64_t benchmark(void) {
    glorp_heap_reset();

    const MiniCProgram *progs = NULL;
    uint32_t nprogs = mc_get_programs(&progs);

    ByteBuf digest_stream;
    bb_init(&digest_stream, 16384);

    for (uint32_t i = 0; i < nprogs; i++) {
        const MiniCProgram *mp = &progs[i];

        TokenList tl;
        if (!mc_lex(mp->source, &tl)) return 0xDEAD000100000000ULL | i;

        Program *ast = mc_parse(&tl);
        if (!ast) return 0xDEAD000200000000ULL | i;

        if (!mc_sema(ast)) return 0xDEAD000300000000ULL | i;

        ByteBuf wasm_mod;
        if (!mc_codegen_wasm(ast, &wasm_mod)) return 0xDEAD000400000000ULL | i;

        int32_t ret = 0;
        uint32_t steps = 0;
        if (!mc_wasm_verify_and_run(wasm_mod.data, wasm_mod.len, "main",
                                    mp->args, mp->nargs, &ret, &steps)) {
            return 0xDEAD000500000000ULL | i;
        }

        /* Strictly verify compiled Wasm output matches native C ground truth! */
        if (ret != mp->expected_ret) return 0xDEAD000600000000ULL | i;

        /* Append emitted .wasm module bytes, return value, and step count to XXH3 stream */
        uint32_t meta_hdr[4] = { i, (uint32_t)wasm_mod.len, (uint32_t)ret, steps };
        bb_append(&digest_stream, meta_hdr, sizeof(meta_hdr));
        bb_append(&digest_stream, wasm_mod.data, wasm_mod.len);
    }

    return XXH64(digest_stream.data, digest_stream.len, 0x2026C0DE12345678ULL);
}
