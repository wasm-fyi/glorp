#include "sanitizer.hpp"
#include "xxhash.h"

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    const CorpusDoc *docs = nullptr;
    uint32_t doc_count = get_corpus_docs(&docs);

    SanitizeStats stats{};
    uint64_t acc = 14695981039346656037ULL;

    // Run 12 deterministic rounds over the Markdown corpus (48 documents parsed & sanitized)
    for (uint32_t round = 0; round < 12u; round++) {
        for (uint32_t i = 0; i < doc_count; i++) {
            AstDoc ast{};
            ast.stats = &stats;
            int32_t max_depth = (i == 2u) ? 10 : 18;
            if (!parse_markdown_to_ast(docs[i].markdown, docs[i].len, ast, max_depth)) {
                __builtin_trap();
            }

            StrBuf html{};
            html.init(2048u);
            render_sanitized_html(ast, html, stats);

            uint64_t ast_h = hash_ast_summary(ast);
            uint64_t html_h = XXH64(html.data, html.len, 0x9e3779b97f4a7c15ULL ^ round);
            acc = glorp_fnv1a64_u64(acc, ast_h ^ html_h);
            acc = glorp_fnv1a64_u64(acc, html.len);
        }
    }

    // Security & parser invariants: ensure XSS payloads blocked, nesting caps caught, GFM tables rendered
    if (stats.docs_parsed != 48u ||
        stats.unsafe_urls_blocked < 48u ||
        stats.unsafe_html_stripped < 48u ||
        stats.nesting_caps_triggered < 12u ||
        stats.tables_rendered < 24u ||
        stats.code_blocks_rendered < 24u) {
        __builtin_trap();
    }

    acc = glorp_fnv1a64_u64(acc, stats.blocks_built);
    acc = glorp_fnv1a64_u64(acc, stats.spans_built);
    acc = glorp_fnv1a64_u64(acc, stats.unsafe_urls_blocked);
    acc = glorp_fnv1a64_u64(acc, stats.unsafe_html_stripped);
    acc = glorp_fnv1a64_u64(acc, stats.nesting_caps_triggered);
    acc = glorp_fnv1a64_u64(acc, stats.tables_rendered);
    acc = glorp_fnv1a64_u64(acc, stats.links_rendered);
    acc = glorp_fnv1a64_u64(acc, stats.images_rendered);
    return acc;
}
