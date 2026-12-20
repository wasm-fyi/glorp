#include "index.h"
#include "lz4.h"

typedef struct {
    const PostingList *list;
    uint32_t block_idx;
    uint32_t in_block_idx;
    uint32_t block_loaded;
    uint32_t cur_doc;
    float    cur_score;
    uint32_t docs[BLOCK_SIZE];
    float    scores[BLOCK_SIZE];
} PostingCursor;

static void load_block(PostingCursor *c, uint32_t blk, SearchResult *stats) {
    const SkipBlock *sb = &c->list->blocks[blk];
    uint8_t raw[BLOCK_SIZE * 8u];
    int dec = LZ4_decompress_safe((const char *)sb->comp_data, (char *)raw, (int)sb->comp_bytes, (int)sizeof(raw));
    if (dec > 0) {
        const uint32_t *d = (const uint32_t *)raw;
        const float *s = (const float *)(raw + sb->count * 4u);
        for (uint32_t i = 0; i < sb->count; i++) {
            c->docs[i] = d[i];
            c->scores[i] = s[i];
        }
    }
    c->block_idx = blk;
    c->in_block_idx = 0;
    c->block_loaded = 1;
    c->cur_doc = c->docs[0];
    c->cur_score = c->scores[0];
    stats->blocks_decoded++;
}

static void init_cursor(PostingCursor *c, const PostingList *list, SearchResult *stats) {
    c->list = list;
    c->block_idx = 0;
    c->in_block_idx = 0;
    c->block_loaded = 0;
    if (list->num_blocks == 0) {
        c->cur_doc = SENTINEL_DOC;
        c->cur_score = 0.0f;
        return;
    }
    load_block(c, 0, stats);
}

static void advance_to(PostingCursor *c, uint32_t target, SearchResult *stats) {
    if (c->cur_doc >= target) return;
    const PostingList *list = c->list;
    uint32_t blk = c->block_idx;

    if (target > list->blocks[blk].max_doc_id) {
        blk++;
        while (blk < list->num_blocks && list->blocks[blk].max_doc_id < target) {
            stats->blocks_skipped++;
            blk++;
        }
        if (blk >= list->num_blocks) {
            c->block_idx = blk;
            c->cur_doc = SENTINEL_DOC;
            c->cur_score = 0.0f;
            return;
        }
        load_block(c, blk, stats);
    }

    uint32_t cnt = list->blocks[blk].count;
    uint32_t pos = simd_find_doc_ge(c->docs, cnt, c->in_block_idx, target);
    if (pos >= cnt) {
        /* Should not happen if max_doc_id >= target, guard safely */
        c->cur_doc = SENTINEL_DOC;
        c->cur_score = 0.0f;
        return;
    }
    c->in_block_idx = pos;
    c->cur_doc = c->docs[pos];
    c->cur_score = c->scores[pos];
}

/* Min-heap of size TOP_K: tie-break smaller doc_id as "higher" priority so larger doc_id gets evicted first */
static inline int hit_worse(ScoredDoc a, ScoredDoc b) {
    if (a.score < b.score) return 1;
    if (a.score > b.score) return 0;
    return a.doc_id > b.doc_id;
}

static void heap_push(ScoredDoc *heap, uint32_t *count, uint32_t doc_id, float score) {
    ScoredDoc cand = { doc_id, score };
    if (*count < TOP_K) {
        uint32_t idx = (*count)++;
        heap[idx] = cand;
        while (idx > 0) {
            uint32_t p = (idx - 1u) >> 1;
            if (hit_worse(heap[idx], heap[p])) {
                ScoredDoc tmp = heap[idx];
                heap[idx] = heap[p];
                heap[p] = tmp;
                idx = p;
            } else {
                break;
            }
        }
    } else if (hit_worse(heap[0], cand)) {
        heap[0] = cand;
        uint32_t idx = 0;
        for (;;) {
            uint32_t l = idx * 2u + 1u;
            uint32_t r = l + 1u;
            uint32_t worst = idx;
            if (l < TOP_K && hit_worse(heap[l], heap[worst])) worst = l;
            if (r < TOP_K && hit_worse(heap[r], heap[worst])) worst = r;
            if (worst == idx) break;
            ScoredDoc tmp = heap[idx];
            heap[idx] = heap[worst];
            heap[worst] = tmp;
            idx = worst;
        }
    }
}

static void sort_hits_desc(ScoredDoc *hits, uint32_t count) {
    for (uint32_t i = 0; i < count; i++) {
        for (uint32_t j = i + 1u; j < count; j++) {
            if (hit_worse(hits[i], hits[j])) {
                ScoredDoc tmp = hits[i];
                hits[i] = hits[j];
                hits[j] = tmp;
            }
        }
    }
}

SearchResult search_maxscore(const InvertedIndex *idx, const uint32_t *term_ids, uint32_t n_terms) {
    SearchResult res;
    res.count = 0;
    res.blocks_decoded = 0;
    res.blocks_skipped = 0;
    res.docs_scored = 0;
    res.non_essential_pruned = 0;
    if (n_terms == 0 || n_terms > MAX_QUERY_LEN) return res;

    PostingCursor cursors[MAX_QUERY_LEN];
    for (uint32_t i = 0; i < n_terms; i++) {
        init_cursor(&cursors[i], &idx->lists[term_ids[i]], &res);
    }

    /* Sort cursors ascending by list->max_score */
    for (uint32_t i = 1; i < n_terms; i++) {
        PostingCursor key = cursors[i];
        int j = (int)i - 1;
        while (j >= 0 && cursors[j].list->max_score > key.list->max_score) {
            cursors[j + 1] = cursors[j];
            j--;
        }
        cursors[j + 1] = key;
    }

    float prefix_upper[MAX_QUERY_LEN];
    float acc = 0.0f;
    for (uint32_t i = 0; i < n_terms; i++) {
        acc += cursors[i].list->max_score;
        prefix_upper[i] = acc;
    }

    uint32_t pivot = 0; /* [0..pivot-1] non-essential, [pivot..n_terms-1] essential */
    float theta = 0.0f;

    while (pivot < n_terms) {
        /* Find minimum doc_id across essential terms */
        uint32_t cur_doc = SENTINEL_DOC;
        for (uint32_t i = pivot; i < n_terms; i++) {
            if (cursors[i].cur_doc < cur_doc) {
                cur_doc = cursors[i].cur_doc;
            }
        }
        if (cur_doc == SENTINEL_DOC) break;

        /* Score all essential terms matching cur_doc and advance them past cur_doc */
        float score = 0.0f;
        for (uint32_t i = pivot; i < n_terms; i++) {
            if (cursors[i].cur_doc == cur_doc) {
                score += cursors[i].cur_score;
                advance_to(&cursors[i], cur_doc + 1u, &res);
            }
        }
        res.docs_scored++;

        /* Check upper bound before evaluating non-essential terms */
        float non_ess_ub = (pivot > 0) ? prefix_upper[pivot - 1u] : 0.0f;
        if (res.count == TOP_K && (score + non_ess_ub) <= theta) {
            res.non_essential_pruned++;
            continue;
        }

        /* Evaluate non-essential terms lazily from highest max_score down */
        for (int i = (int)pivot - 1; i >= 0; i--) {
            float rem_ub = (i > 0) ? prefix_upper[i - 1] : 0.0f;
            advance_to(&cursors[i], cur_doc, &res);
            if (cursors[i].cur_doc == cur_doc) {
                score += cursors[i].cur_score;
            }
            if (res.count == TOP_K && (score + rem_ub) <= theta) {
                break;
            }
        }

        if (res.count < TOP_K || score >= theta) {
            heap_push(res.hits, &res.count, cur_doc, score);
            if (res.count == TOP_K) {
                theta = res.hits[0].score;
                while (pivot < n_terms && prefix_upper[pivot] < theta) {
                    pivot++;
                }
            }
        }
    }

    sort_hits_desc(res.hits, res.count);
    return res;
}

SearchResult search_exhaustive(const InvertedIndex *idx, const uint32_t *term_ids, uint32_t n_terms) {
    SearchResult res;
    res.count = 0;
    res.blocks_decoded = 0;
    res.blocks_skipped = 0;
    res.docs_scored = 0;
    res.non_essential_pruned = 0;
    if (n_terms == 0 || n_terms > MAX_QUERY_LEN) return res;

    PostingCursor cursors[MAX_QUERY_LEN];
    for (uint32_t i = 0; i < n_terms; i++) {
        init_cursor(&cursors[i], &idx->lists[term_ids[i]], &res);
    }

    for (;;) {
        uint32_t cur_doc = SENTINEL_DOC;
        for (uint32_t i = 0; i < n_terms; i++) {
            if (cursors[i].cur_doc < cur_doc) cur_doc = cursors[i].cur_doc;
        }
        if (cur_doc == SENTINEL_DOC) break;

        float score = 0.0f;
        for (uint32_t i = 0; i < n_terms; i++) {
            if (cursors[i].cur_doc == cur_doc) {
                score += cursors[i].cur_score;
                advance_to(&cursors[i], cur_doc + 1u, &res);
            }
        }
        res.docs_scored++;
        heap_push(res.hits, &res.count, cur_doc, score);
    }

    sort_hits_desc(res.hits, res.count);
    return res;
}
