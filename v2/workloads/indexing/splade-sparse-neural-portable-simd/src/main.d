module main;

import types;
import splade_encoder;
import block_index;
import bmw_scorer;

extern (C) @nogc nothrow:

private ulong fnv_mix(ulong h, ulong v) {
    return (h ^ v) * 1099511628211UL;
}

ulong benchmark() {
    glorp_heap_reset();

    ulong rng = 0x517A0E5C9B3A1107UL;
    SparseDoc* docs = cast(SparseDoc*)glorp_malloc(NUM_DOCS * SparseDoc.sizeof);
    for (uint d = 0; d < NUM_DOCS; d++) {
        encode_splade_document(d, &rng, &docs[d]);
    }

    InvertedIndex idx;
    build_inverted_index(docs, NUM_DOCS, VOCAB_SIZE, &idx);

    ulong checksum = 14695981039346656037UL;
    uint total_evals = 0;
    uint* batch_buf = cast(uint*)glorp_malloc(BLOCK_SIZE * uint.sizeof);

    // Run 64 SPLADE neural-expanded queries via Block-Max WAND
    for (uint q = 0; q < 64; q++) {
        SparseEntry[MAX_QUERY_TERMS] qterms;
        uint qlen = encode_splade_query(q, &rng, qterms.ptr);

        ScoredDoc[TOP_K] bmw_topk;
        uint evals = 0;
        uint nres = run_block_max_wand(&idx, qterms.ptr, qlen, TOP_K, bmw_topk.ptr, &evals);
        total_evals += evals;

        // Cross-check first 12 queries against exhaustive SIMD128 quantized dot-product
        if (q < 12) {
            ScoredDoc[TOP_K] exact_topk;
            uint nexact = run_exact_exhaustive(docs, NUM_DOCS, qterms.ptr, qlen, TOP_K, exact_topk.ptr);
            if (nexact != nres) {
                return checksum ^ 0xBAD00001UL;
            }
            for (uint i = 0; i < nres; i++) {
                if (bmw_topk[i].doc_id != exact_topk[i].doc_id ||
                    bmw_topk[i].score != exact_topk[i].score) {
                    return checksum ^ 0xBAD00002UL;
                }
            }
        }

        // Also exercise SIMD batch scoring on first query term block
        if (qlen > 0 && idx.lists[qterms[0].term_id].num_postings > 0) {
            const(PostingList)* pl = &idx.lists[qterms[0].term_id];
            uint cnt = pl.blocks[0].count;
            uint bsum = splade_batch_score_u8(pl.weights, cnt, qterms[0].weight, batch_buf);
            checksum = fnv_mix(checksum, cast(ulong)bsum);
        }

        ulong qhash = XXH64(bmw_topk.ptr, nres * ScoredDoc.sizeof, 0x9E3779B97F4A7C15UL ^ q);
        checksum = fnv_mix(checksum, qhash);
        checksum = fnv_mix(checksum, cast(ulong)nres);
    }

    checksum = fnv_mix(checksum, cast(ulong)total_evals);
    return checksum;
}
