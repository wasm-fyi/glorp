#include "index.h"

/* Min-heap ordered by (score ASC, doc_id DESC) so top-K keeps highest scores and lowest doc_ids on ties */
static inline bool better_doc(ScoredDoc a, ScoredDoc b) {
    if (a.score != b.score) return a.score > b.score;
    return a.doc_id < b.doc_id;
}

static void heap_sift_down(ScoredDoc *h, uint32_t n, uint32_t idx) {
    while (1) {
        uint32_t smallest = idx;
        uint32_t l = 2u * idx + 1u;
        uint32_t r = 2u * idx + 2u;
        if (l < n && better_doc(h[smallest], h[l])) smallest = l;
        if (r < n && better_doc(h[smallest], h[r])) smallest = r;
        if (smallest == idx) break;
        ScoredDoc tmp = h[idx];
        h[idx] = h[smallest];
        h[smallest] = tmp;
        idx = smallest;
    }
}

static void heap_insert(ScoredDoc *h, uint32_t *n, ScoredDoc cand) {
    if (*n < TOP_K) {
        uint32_t idx = (*n)++;
        h[idx] = cand;
        while (idx > 0) {
            uint32_t p = (idx - 1u) / 2u;
            if (better_doc(h[p], h[idx])) {
                ScoredDoc tmp = h[p];
                h[p] = h[idx];
                h[idx] = tmp;
                idx = p;
            } else {
                break;
            }
        }
    } else if (better_doc(cand, h[0])) {
        h[0] = cand;
        heap_sift_down(h, *n, 0);
    }
}

static void sort_topk_desc(ScoredDoc *h, uint32_t n) {
    for (uint32_t i = 0; i < n; i++) {
        for (uint32_t j = i + 1u; j < n; j++) {
            if (better_doc(h[j], h[i])) {
                ScoredDoc tmp = h[i];
                h[i] = h[j];
                h[j] = tmp;
            }
        }
    }
}

QueryResult query_wand(const InvertedIndex *idx, const TermEntry *const *terms, uint32_t n_terms) {
    QueryResult res;
    res.count = 0;
    res.docs_scored = 0;
    res.cursor_advances = 0;

    PostingCursor cursors[MAX_QUERY_TERMS];
    uint32_t active = 0;
    for (uint32_t i = 0; i < n_terms && i < MAX_QUERY_TERMS; i++) {
        if (!terms[i] || terms[i]->df == 0) continue;
        cursor_init(&cursors[active], idx, terms[i]);
        if (!cursors[active].exhausted) active++;
    }

    double theta = 0.0;
    while (active > 0) {
        /* Sort active cursors by cur_doc ascending */
        for (uint32_t i = 1; i < active; i++) {
            PostingCursor key = cursors[i];
            int32_t j = (int32_t)i - 1;
            while (j >= 0 && cursors[j].cur_doc > key.cur_doc) {
                cursors[j + 1] = cursors[j];
                j--;
            }
            cursors[j + 1] = key;
        }

        double ub_sum = 0.0;
        int32_t pivot = -1;
        for (uint32_t i = 0; i < active; i++) {
            ub_sum += cursors[i].upper_bound;
            if (res.count < TOP_K || ub_sum >= theta) {
                pivot = (int32_t)i;
                break;
            }
        }
        if (pivot < 0) break;

        uint32_t pivot_doc = cursors[pivot].cur_doc;

        /* Skip ahead until all cursors at pivot_doc are included */
        while ((uint32_t)(pivot + 1) < active && cursors[pivot + 1].cur_doc == pivot_doc) {
            pivot++;
        }

        if (cursors[0].cur_doc == pivot_doc) {
            /* Evaluate exact BM25 score for pivot_doc */
            double score = 0.0;
            uint32_t dl = idx->doc_len[pivot_doc];
            uint32_t new_active = 0;
            for (uint32_t i = 0; i < active; i++) {
                if (cursors[i].cur_doc == pivot_doc) {
                    score += bm25_tf_score(cursors[i].idf, cursors[i].cur_tf, dl, idx->avg_dl);
                    res.cursor_advances++;
                    if (cursor_next(&cursors[i])) {
                        cursors[new_active++] = cursors[i];
                    }
                } else {
                    cursors[new_active++] = cursors[i];
                }
            }
            active = new_active;
            res.docs_scored++;
            heap_insert(res.results, &res.count, (ScoredDoc){pivot_doc, score});
            if (res.count == TOP_K) theta = res.results[0].score;
        } else {
            /* Advance cursor 0 (furthest behind pivot_doc) directly to pivot_doc */
            res.cursor_advances++;
            if (!cursor_advance_to(&cursors[0], pivot_doc)) {
                cursors[0] = cursors[active - 1u];
                active--;
            }
        }
    }

    sort_topk_desc(res.results, res.count);
    return res;
}

QueryResult query_daat(const InvertedIndex *idx, const TermEntry *const *terms, uint32_t n_terms) {
    QueryResult res;
    res.count = 0;
    res.docs_scored = 0;
    res.cursor_advances = 0;

    PostingCursor cursors[MAX_QUERY_TERMS];
    uint32_t active = 0;
    for (uint32_t i = 0; i < n_terms && i < MAX_QUERY_TERMS; i++) {
        if (!terms[i] || terms[i]->df == 0) continue;
        cursor_init(&cursors[active], idx, terms[i]);
        if (!cursors[active].exhausted) active++;
    }

    while (active > 0) {
        uint32_t min_doc = cursors[0].cur_doc;
        for (uint32_t i = 1; i < active; i++) {
            if (cursors[i].cur_doc < min_doc) min_doc = cursors[i].cur_doc;
        }
        double score = 0.0;
        uint32_t dl = idx->doc_len[min_doc];
        uint32_t new_active = 0;
        for (uint32_t i = 0; i < active; i++) {
            if (cursors[i].cur_doc == min_doc) {
                score += bm25_tf_score(cursors[i].idf, cursors[i].cur_tf, dl, idx->avg_dl);
                res.cursor_advances++;
                if (cursor_next(&cursors[i])) {
                    cursors[new_active++] = cursors[i];
                }
            } else {
                cursors[new_active++] = cursors[i];
            }
        }
        active = new_active;
        res.docs_scored++;
        heap_insert(res.results, &res.count, (ScoredDoc){min_doc, score});
    }

    sort_topk_desc(res.results, res.count);
    return res;
}
