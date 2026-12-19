#include "scorer.h"
#include "glorp_shim.h"

#define DOC_INF 0xFFFFFFFFu

typedef struct TermCursor {
    const PostingList *pl;
    float q_weight;
    float list_max;
    float idf;
    uint32_t block_idx;
    uint16_t post_idx;
    uint32_t cur_doc;
} TermCursor;

static void cursor_sync(TermCursor *c) {
    if (c->block_idx >= c->pl->num_blocks) {
        c->cur_doc = DOC_INF;
        return;
    }
    const PostingBlock *blk = &c->pl->blocks[c->block_idx];
    if (c->post_idx >= blk->count) {
        c->block_idx++;
        c->post_idx = 0;
        if (c->block_idx >= c->pl->num_blocks) {
            c->cur_doc = DOC_INF;
            return;
        }
        blk = &c->pl->blocks[c->block_idx];
    }
    c->cur_doc = blk->doc_ids[c->post_idx];
}

static void cursor_advance_to(TermCursor *c, uint32_t target_doc, uint32_t *blocks_skipped) {
    if (c->cur_doc >= target_doc || c->cur_doc == DOC_INF) return;
    while (c->block_idx < c->pl->num_blocks && c->pl->blocks[c->block_idx].max_doc_id < target_doc) {
        c->block_idx++;
        c->post_idx = 0;
        if (blocks_skipped) (*blocks_skipped)++;
    }
    if (c->block_idx >= c->pl->num_blocks) {
        c->cur_doc = DOC_INF;
        return;
    }
    const PostingBlock *blk = &c->pl->blocks[c->block_idx];
    uint16_t lo = c->post_idx;
    uint16_t hi = blk->count;
    while (lo < hi) {
        uint16_t mid = (uint16_t)((lo + hi) >> 1);
        if (blk->doc_ids[mid] < target_doc) {
            lo = (uint16_t)(mid + 1u);
        } else {
            hi = mid;
        }
    }
    c->post_idx = lo;
    cursor_sync(c);
}

static float cursor_block_max(const TermCursor *c, ScoreMode mode) {
    if (c->block_idx >= c->pl->num_blocks) return 0.0f;
    const PostingBlock *blk = &c->pl->blocks[c->block_idx];
    float bm = (mode == MODE_BM25) ? blk->block_max_bm25 : blk->block_max_splade;
    return bm * c->q_weight;
}

static uint32_t cursor_block_end_doc(const TermCursor *c) {
    if (c->block_idx >= c->pl->num_blocks) return DOC_INF;
    return c->pl->blocks[c->block_idx].max_doc_id;
}

static float cursor_score_current(const TermCursor *c, const SparseIndex *idx, ScoreMode mode) {
    const PostingBlock *blk = &c->pl->blocks[c->block_idx];
    uint32_t doc = blk->doc_ids[c->post_idx];
    if (mode == MODE_BM25) {
        float tf = (float)blk->tfs[c->post_idx];
        return c->q_weight * c->idf * (tf * 2.2f) / (tf + idx->doc_norm_k[doc]);
    } else {
        float imp = (float)blk->impacts[c->post_idx] / 255.0f;
        return c->q_weight * imp * (0.4f + 0.6f * c->idf);
    }
}

static void sort_cursors(TermCursor *cursors, uint32_t n) {
    for (uint32_t i = 1; i < n; i++) {
        TermCursor key = cursors[i];
        uint32_t j = i;
        while (j > 0 && cursors[j - 1].cur_doc > key.cur_doc) {
            cursors[j] = cursors[j - 1];
            j--;
        }
        cursors[j] = key;
    }
}

static int scored_better(ScoredDoc a, ScoredDoc b) {
    if (a.score > b.score) return 1;
    if (a.score < b.score) return 0;
    return a.doc_id < b.doc_id;
}

/* Min-heap of size TOP_K (index 0 holds weakest entry in top-K) */
static void heap_sift_down(ScoredDoc heap[TOP_K], uint32_t n, uint32_t idx) {
    while (1) {
        uint32_t l = idx * 2u + 1u;
        uint32_t r = l + 1u;
        uint32_t smallest = idx;
        if (l < n && scored_better(heap[smallest], heap[l])) smallest = l;
        if (r < n && scored_better(heap[smallest], heap[r])) smallest = r;
        if (smallest == idx) break;
        ScoredDoc tmp = heap[idx];
        heap[idx] = heap[smallest];
        heap[smallest] = tmp;
        idx = smallest;
    }
}

static void topk_push(ScoredDoc heap[TOP_K], uint32_t *count, ScoredDoc cand) {
    if (*count < TOP_K) {
        heap[*count] = cand;
        uint32_t idx = *count;
        (*count)++;
        while (idx > 0) {
            uint32_t p = (idx - 1u) >> 1;
            if (scored_better(heap[p], heap[idx])) {
                ScoredDoc tmp = heap[p];
                heap[p] = heap[idx];
                heap[idx] = tmp;
                idx = p;
            } else {
                break;
            }
        }
    } else if (scored_better(cand, heap[0])) {
        heap[0] = cand;
        heap_sift_down(heap, *count, 0);
    }
}

static void sort_topk_desc(ScoredDoc arr[TOP_K], uint32_t n) {
    for (uint32_t i = 0; i < n; i++) {
        for (uint32_t j = i + 1; j < n; j++) {
            if (scored_better(arr[j], arr[i])) {
                ScoredDoc tmp = arr[i];
                arr[i] = arr[j];
                arr[j] = tmp;
            }
        }
    }
}

void score_query_bmw(
    const SparseIndex *idx,
    const SparseQuery *q,
    ScoreMode mode,
    QueryStats *out_stats
) {
    TermCursor cursors[MAX_QUERY_TERMS];
    uint32_t n_cur = 0;
    for (uint32_t i = 0; i < q->num_terms; i++) {
        const PostingList *pl = &idx->lists[q->terms[i].term_id];
        if (pl->df == 0) continue;
        TermCursor *c = &cursors[n_cur++];
        c->pl = pl;
        c->q_weight = q->terms[i].weight;
        c->list_max = ((mode == MODE_BM25) ? pl->list_max_bm25 : pl->list_max_splade) * c->q_weight;
        c->idf = pl->idf;
        c->block_idx = 0;
        c->post_idx = 0;
        cursor_sync(c);
    }

    out_stats->result_count = 0;
    out_stats->blocks_evaluated = 0;
    out_stats->blocks_skipped = 0;
    out_stats->postings_scored = 0;

    if (n_cur == 0) return;

    for (;;) {
        sort_cursors(cursors, n_cur);
        while (n_cur > 0 && cursors[n_cur - 1].cur_doc == DOC_INF) {
            n_cur--;
        }
        if (n_cur == 0) break;

        float threshold = (out_stats->result_count == TOP_K) ? out_stats->topk[0].score : 0.0f;

        /* Find WAND pivot using list upper bounds */
        float ub_sum = 0.0f;
        uint32_t pivot = n_cur;
        for (uint32_t i = 0; i < n_cur; i++) {
            ub_sum += cursors[i].list_max;
            if (ub_sum > threshold) {
                pivot = i;
                break;
            }
        }
        if (pivot >= n_cur) break;

        uint32_t pivot_doc = cursors[pivot].cur_doc;
        while (pivot + 1u < n_cur && cursors[pivot + 1u].cur_doc == pivot_doc) {
            pivot++;
        }

        if (cursors[0].cur_doc < pivot_doc) {
            /* No doc < pivot_doc can exceed threshold without cursor[pivot]. */
            for (uint32_t i = 0; i < pivot; i++) {
                if (cursors[i].cur_doc < pivot_doc) {
                    cursor_advance_to(&cursors[i], pivot_doc, &out_stats->blocks_skipped);
                }
            }
            continue;
        }

        /* All cursors [0..pivot] are strictly aligned at pivot_doc */
        float bm_sum = 0.0f;
        uint32_t min_block_end = DOC_INF;
        for (uint32_t i = 0; i <= pivot; i++) {
            bm_sum += cursor_block_max(&cursors[i], mode);
            uint32_t bend = cursor_block_end_doc(&cursors[i]);
            if (bend < min_block_end) min_block_end = bend;
        }
        out_stats->blocks_evaluated++;

        if (bm_sum <= threshold) {
            /* Block-max region [pivot_doc, next_target - 1] cannot beat threshold */
            uint32_t next_target = (min_block_end < DOC_INF) ? (min_block_end + 1u) : DOC_INF;
            if (pivot + 1u < n_cur && cursors[pivot + 1u].cur_doc < next_target) {
                next_target = cursors[pivot + 1u].cur_doc;
            }
            if (next_target <= pivot_doc) next_target = pivot_doc + 1u;
            for (uint32_t i = 0; i <= pivot; i++) {
                cursor_advance_to(&cursors[i], next_target, &out_stats->blocks_skipped);
            }
            out_stats->blocks_skipped++;
            continue;
        }

        /* Score pivot_doc across aligned cursors [0..pivot] */
        float score = 0.0f;
        for (uint32_t i = 0; i <= pivot; i++) {
            score += cursor_score_current(&cursors[i], idx, mode);
            out_stats->postings_scored++;
            cursors[i].post_idx++;
            cursor_sync(&cursors[i]);
        }
        ScoredDoc sd = { pivot_doc, score };
        topk_push(out_stats->topk, &out_stats->result_count, sd);
    }

    sort_topk_desc(out_stats->topk, out_stats->result_count);
}

void score_query_exhaustive(
    const SparseIndex *idx,
    const SparseQuery *q,
    ScoreMode mode,
    ScoredDoc out_topk[TOP_K],
    uint32_t *out_count
) {
    float *scores = (float *)glorp_calloc(idx->num_docs, sizeof(float));
    for (uint32_t i = 0; i < q->num_terms; i++) {
        const PostingList *pl = &idx->lists[q->terms[i].term_id];
        float qw = q->terms[i].weight;
        for (uint32_t bi = 0; bi < pl->num_blocks; bi++) {
            const PostingBlock *blk = &pl->blocks[bi];
            for (uint16_t j = 0; j < blk->count; j++) {
                uint32_t d = blk->doc_ids[j];
                if (mode == MODE_BM25) {
                    float tf = (float)blk->tfs[j];
                    scores[d] += qw * pl->idf * (tf * 2.2f) / (tf + idx->doc_norm_k[d]);
                } else {
                    float imp = (float)blk->impacts[j] / 255.0f;
                    scores[d] += qw * imp * (0.4f + 0.6f * pl->idf);
                }
            }
        }
    }

    *out_count = 0;
    for (uint32_t d = 0; d < idx->num_docs; d++) {
        if (scores[d] > 0.0f) {
            ScoredDoc sd = { d, scores[d] };
            topk_push(out_topk, out_count, sd);
        }
    }
    sort_topk_desc(out_topk, *out_count);
    glorp_free(scores);
}
