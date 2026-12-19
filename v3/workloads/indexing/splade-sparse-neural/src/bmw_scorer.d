module bmw_scorer;

import types;
import block_index;

extern (C) @nogc nothrow:

private void heap_push_topk(ScoredDoc* heap, uint* heap_size, uint k, uint doc_id, uint score) {
    if (*heap_size < k) {
        uint idx = (*heap_size)++;
        heap[idx].doc_id = doc_id;
        heap[idx].score = score;
        // sift up min-heap
        while (idx > 0) {
            uint parent = (idx - 1u) >> 1;
            if (heap[parent].score <= heap[idx].score) break;
            ScoredDoc tmp = heap[parent];
            heap[parent] = heap[idx];
            heap[idx] = tmp;
            idx = parent;
        }
    } else if (score > heap[0].score || (score == heap[0].score && doc_id < heap[0].doc_id)) {
        heap[0].doc_id = doc_id;
        heap[0].score = score;
        // sift down min-heap
        uint idx = 0;
        while (true) {
            uint l = (idx << 1) + 1u;
            uint r = l + 1u;
            uint smallest = idx;
            if (l < k && (heap[l].score < heap[smallest].score ||
                (heap[l].score == heap[smallest].score && heap[l].doc_id > heap[smallest].doc_id))) {
                smallest = l;
            }
            if (r < k && (heap[r].score < heap[smallest].score ||
                (heap[r].score == heap[smallest].score && heap[r].doc_id > heap[smallest].doc_id))) {
                smallest = r;
            }
            if (smallest == idx) break;
            ScoredDoc tmp = heap[idx];
            heap[idx] = heap[smallest];
            heap[smallest] = tmp;
            idx = smallest;
        }
    }
}

private void sort_cursors(QueryCursor* cursors, uint n) {
    for (uint i = 1; i < n; i++) {
        QueryCursor key = cursors[i];
        uint j = i;
        while (j > 0 && cursors[j - 1].cur_doc > key.cur_doc) {
            cursors[j] = cursors[j - 1];
            j--;
        }
        cursors[j] = key;
    }
}

// Block-Max WAND DAAT retrieval over quantized SPLADE postings.
uint run_block_max_wand(
    const(InvertedIndex)* idx,
    const(SparseEntry)* qterms,
    uint qlen,
    uint k,
    ScoredDoc* out_topk,
    uint* out_evals
) {
    QueryCursor[MAX_QUERY_TERMS] cursors;
    uint ncur = 0;
    for (uint i = 0; i < qlen; i++) {
        uint tid = qterms[i].term_id;
        if (tid < idx.vocab_size && idx.lists[tid].num_postings > 0) {
            cursor_init(&cursors[ncur], &idx.lists[tid], qterms[i].weight);
            ncur++;
        }
    }
    if (ncur == 0) {
        *out_evals = 0;
        return 0;
    }

    ScoredDoc[TOP_K] heap;
    uint heap_sz = 0;
    uint threshold = 0;
    uint evals = 0;

    while (true) {
        sort_cursors(cursors.ptr, ncur);
        // Shrink active cursor count for exhausted cursors
        while (ncur > 0 && cursors[ncur - 1].cur_doc == SENTINEL_DOC) {
            ncur--;
        }
        if (ncur == 0) break;

        // 1. WAND global-upper-bound pivot selection
        uint ub_sum = 0;
        uint pivot = ncur;
        for (uint i = 0; i < ncur; i++) {
            ub_sum += cursors[i].upper_bound;
            if (ub_sum > threshold) {
                pivot = i;
                break;
            }
        }
        if (pivot >= ncur) break;

        uint pivot_doc = cursors[pivot].cur_doc;
        if (pivot_doc == SENTINEL_DOC) break;

        // Advance pivot to include all ties at pivot_doc
        while (pivot + 1u < ncur && cursors[pivot + 1u].cur_doc == pivot_doc) {
            pivot++;
        }

        // 2. Block-Max WAND refinement: tighten upper bound using block_max at pivot_doc
        uint bm_sum = 0;
        for (uint i = 0; i <= pivot; i++) {
            bm_sum += cursor_block_max_at(&cursors[i], pivot_doc);
        }

        if (bm_sum <= threshold) {
            // Skip past pivot_doc safely using shallow block boundary of cursors[0..pivot]
            uint next_target = pivot_doc + 1u;
            uint min_block_end = SENTINEL_DOC;
            for (uint i = 0; i <= pivot; i++) {
                const(PostingList)* pl = cursors[i].list;
                uint b = cursors[i].block_idx;
                while (b < pl.num_blocks && pl.blocks[b].max_doc < pivot_doc) {
                    b++;
                }
                if (b < pl.num_blocks && pl.blocks[b].max_doc + 1u < min_block_end) {
                    min_block_end = pl.blocks[b].max_doc + 1u;
                }
            }
            if (pivot + 1u < ncur && cursors[pivot + 1u].cur_doc < min_block_end) {
                min_block_end = cursors[pivot + 1u].cur_doc;
            }
            if (min_block_end > next_target && min_block_end != SENTINEL_DOC) {
                next_target = min_block_end;
            }
            cursor_next_geq(&cursors[0], next_target);
            continue;
        }

        // 3. Evaluate pivot_doc if cursors[0] is aligned at pivot_doc
        if (cursors[0].cur_doc == pivot_doc) {
            uint score = 0;
            for (uint i = 0; i < ncur && cursors[i].cur_doc == pivot_doc; i++) {
                score += cast(uint)cursors[i].q_weight * cast(uint)cursors[i].cur_weight;
                cursor_next_geq(&cursors[i], pivot_doc + 1u);
            }
            evals++;
            if (score > threshold || heap_sz < k) {
                heap_push_topk(heap.ptr, &heap_sz, k, pivot_doc, score);
                if (heap_sz == k) {
                    threshold = heap[0].score;
                }
            }
        } else {
            // Advance preceding cursors up to pivot_doc
            for (uint i = 0; i < pivot; i++) {
                if (cursors[i].cur_doc < pivot_doc) {
                    cursor_next_geq(&cursors[i], pivot_doc);
                }
            }
        }
    }

    // Copy and sort top-k descending by score (tie-break ascending doc_id)
    for (uint i = 0; i < heap_sz; i++) {
        out_topk[i] = heap[i];
    }
    for (uint i = 1; i < heap_sz; i++) {
        ScoredDoc key = out_topk[i];
        uint j = i;
        while (j > 0 && (out_topk[j - 1].score < key.score ||
               (out_topk[j - 1].score == key.score && out_topk[j - 1].doc_id > key.doc_id))) {
            out_topk[j] = out_topk[j - 1];
            j--;
        }
        out_topk[j] = key;
    }
    *out_evals = evals;
    return heap_sz;
}

// Exhaustive exact dot-product verifier using SIMD128 quantized u8 dot product
uint run_exact_exhaustive(
    const(SparseDoc)* docs,
    uint num_docs,
    const(SparseEntry)* qterms,
    uint qlen,
    uint k,
    ScoredDoc* out_topk
) {
    ubyte[VOCAB_SIZE] qvec;
    for (uint i = 0; i < VOCAB_SIZE; i++) qvec[i] = 0;
    for (uint i = 0; i < qlen; i++) {
        qvec[qterms[i].term_id] = qterms[i].weight;
    }

    ScoredDoc[TOP_K] heap;
    uint heap_sz = 0;

    ubyte[MAX_DOC_TERMS] doc_w;
    ubyte[MAX_DOC_TERMS] q_w;

    for (uint d = 0; d < num_docs; d++) {
        const(SparseDoc)* doc = &docs[d];
        uint n = doc.len;
        for (uint i = 0; i < n; i++) {
            doc_w[i] = doc.terms[i].weight;
            q_w[i] = qvec[doc.terms[i].term_id];
        }
        uint score = splade_quantized_dot_simd(doc_w.ptr, q_w.ptr, n);
        if (score > 0) {
            heap_push_topk(heap.ptr, &heap_sz, k, doc.doc_id, score);
        }
    }

    for (uint i = 0; i < heap_sz; i++) out_topk[i] = heap[i];
    for (uint i = 1; i < heap_sz; i++) {
        ScoredDoc key = out_topk[i];
        uint j = i;
        while (j > 0 && (out_topk[j - 1].score < key.score ||
               (out_topk[j - 1].score == key.score && out_topk[j - 1].doc_id > key.doc_id))) {
            out_topk[j] = out_topk[j - 1];
            j--;
        }
        out_topk[j] = key;
    }
    return heap_sz;
}
