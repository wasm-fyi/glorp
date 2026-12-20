module block_index;

import types;

extern (C) @nogc nothrow:

void build_inverted_index(const(SparseDoc)* docs, uint num_docs, uint vocab_size, InvertedIndex* idx) {
    idx.num_docs = num_docs;
    idx.vocab_size = vocab_size;
    idx.lists = cast(PostingList*)glorp_calloc(vocab_size, PostingList.sizeof);

    uint* counts = cast(uint*)glorp_calloc(vocab_size, uint.sizeof);
    for (uint d = 0; d < num_docs; d++) {
        const(SparseDoc)* doc = &docs[d];
        for (uint i = 0; i < doc.len; i++) {
            uint tid = doc.terms[i].term_id;
            if (tid < vocab_size) {
                counts[tid]++;
            }
        }
    }

    // Allocate posting arrays per term
    uint* write_pos = cast(uint*)glorp_calloc(vocab_size, uint.sizeof);
    for (uint t = 0; t < vocab_size; t++) {
        uint c = counts[t];
        idx.lists[t].term_id = t;
        idx.lists[t].num_postings = c;
        if (c > 0) {
            idx.lists[t].doc_ids = cast(uint*)glorp_malloc(c * uint.sizeof);
            idx.lists[t].weights = cast(ubyte*)glorp_malloc(c * ubyte.sizeof);
            uint nb = (c + BLOCK_SIZE - 1u) / BLOCK_SIZE;
            idx.lists[t].num_blocks = nb;
            idx.lists[t].blocks = cast(PostingBlock*)glorp_malloc(nb * PostingBlock.sizeof);
        }
    }

    // Populate postings in ascending doc_id order
    for (uint d = 0; d < num_docs; d++) {
        const(SparseDoc)* doc = &docs[d];
        for (uint i = 0; i < doc.len; i++) {
            uint tid = doc.terms[i].term_id;
            if (tid < vocab_size) {
                uint p = write_pos[tid]++;
                idx.lists[tid].doc_ids[p] = doc.doc_id;
                idx.lists[tid].weights[p] = doc.terms[i].weight;
            }
        }
    }

    // Build block-max metadata using SIMD128 block-max reduction
    for (uint t = 0; t < vocab_size; t++) {
        PostingList* pl = &idx.lists[t];
        if (pl.num_postings == 0) continue;
        ubyte gmax = 0;
        for (uint b = 0; b < pl.num_blocks; b++) {
            uint off = b * BLOCK_SIZE;
            uint rem = pl.num_postings - off;
            uint cnt = rem < BLOCK_SIZE ? rem : BLOCK_SIZE;
            ubyte bmax = splade_block_max_simd(&pl.weights[off], cnt);
            pl.blocks[b].offset = off;
            pl.blocks[b].count = cnt;
            pl.blocks[b].block_max = bmax;
            pl.blocks[b].max_doc = pl.doc_ids[off + cnt - 1u];
            if (bmax > gmax) gmax = bmax;
        }
        pl.global_max = gmax;
    }

    glorp_free(counts);
    glorp_free(write_pos);
}

void cursor_init(QueryCursor* c, const(PostingList)* pl, ubyte q_weight) {
    c.list = pl;
    c.q_weight = q_weight;
    c.block_idx = 0;
    c.pos = 0;
    if (pl.num_postings > 0) {
        c.cur_doc = pl.doc_ids[0];
        c.cur_weight = pl.weights[0];
        c.upper_bound = cast(uint)q_weight * cast(uint)pl.global_max;
    } else {
        c.cur_doc = SENTINEL_DOC;
        c.cur_weight = 0;
        c.upper_bound = 0;
    }
}

// Advances cursor to first doc >= target using block max_doc skipping + binary search
void cursor_next_geq(QueryCursor* c, uint target) {
    const(PostingList)* pl = c.list;
    if (c.cur_doc >= target || c.cur_doc == SENTINEL_DOC) return;

    uint nb = pl.num_blocks;
    uint b = c.block_idx;
    while (b < nb && pl.blocks[b].max_doc < target) {
        b++;
    }
    if (b >= nb) {
        c.block_idx = nb;
        c.pos = pl.num_postings;
        c.cur_doc = SENTINEL_DOC;
        c.cur_weight = 0;
        return;
    }

    c.block_idx = b;
    uint lo = pl.blocks[b].offset;
    if (c.pos > lo) lo = c.pos;
    uint hi = pl.blocks[b].offset + pl.blocks[b].count;

    // Binary search within block
    while (lo < hi) {
        uint mid = lo + ((hi - lo) >> 1);
        if (pl.doc_ids[mid] < target) {
            lo = mid + 1u;
        } else {
            hi = mid;
        }
    }

    if (lo < pl.num_postings) {
        c.pos = lo;
        c.cur_doc = pl.doc_ids[lo];
        c.cur_weight = pl.weights[lo];
    } else {
        c.pos = pl.num_postings;
        c.cur_doc = SENTINEL_DOC;
        c.cur_weight = 0;
    }
}

// Returns block-max upper bound score for target doc if inside a valid block (or advances block_idx)
uint cursor_block_max_at(const(QueryCursor)* c, uint target) {
    const(PostingList)* pl = c.list;
    uint b = c.block_idx;
    uint nb = pl.num_blocks;
    while (b < nb && pl.blocks[b].max_doc < target) {
        b++;
    }
    if (b >= nb) return 0;
    return cast(uint)c.q_weight * cast(uint)pl.blocks[b].block_max;
}
