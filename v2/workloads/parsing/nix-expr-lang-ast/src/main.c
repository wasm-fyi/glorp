#include "nix.h"
#include "xxhash.h"

uint64_t benchmark(void) {
    uint64_t h = 0x9E3779B97F4A7C15ULL;
    uint32_t fixed_cnt = nix_corpus_count();

    for (uint32_t pass = 0; pass < 4; pass++) {
        glorp_heap_reset();
        for (uint32_t ci = 0; ci < fixed_cnt; ci++) {
            uint32_t len = 0;
            const char *src = nix_get_corpus(ci, &len);
            NixParser *p = (NixParser *)glorp_malloc(sizeof(NixParser));
            memset(p, 0, sizeof(*p));
            nix_lex(p, src, len);
            int32_t root = nix_parse(p);
            h = nix_hash_ast(p, root, h);
            h = nix_eval_program(p, root, h);
        }

        for (uint32_t k = 0; k < 12; k++) {
            uint32_t len = 0;
            const char *src = nix_build_procedural(k + pass * 16, &len);
            NixParser *p = (NixParser *)glorp_malloc(sizeof(NixParser));
            memset(p, 0, sizeof(*p));
            nix_lex(p, src, len);
            int32_t root = nix_parse(p);
            h = nix_hash_ast(p, root, h);
            h = nix_eval_program(p, root, h);
        }
    }
    return h;
}
