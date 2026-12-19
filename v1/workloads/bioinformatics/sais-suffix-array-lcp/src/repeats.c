#include "sais.h"
#include "glorp_shim.h"

typedef struct {
    int32_t l;
    int32_t lcp;
    uint8_t first_bwt;
    uint8_t left_diverse;
} LcpInterval;

void analyze_maximal_repeats(
    const uint8_t *T,
    const int32_t *SA,
    const int32_t *LCP,
    const uint8_t *BWT,
    int32_t n,
    int32_t min_len,
    RepeatStats *out
) {
    (void)T;
    out->unique_substrings = 0;
    out->maximal_repeat_intervals = 0;
    out->supermaximal_repeats = 0;
    out->longest_repeat_len = 0;
    out->longest_repeat_pos1 = 0;
    out->longest_repeat_pos2 = 0;
    for (int i = 0; i < 8; i++) out->length_hist[i] = 0;
    out->repeat_hash = glorp_fnv1a64_init();

    /* Count total distinct substrings in T[0..n-2] (excluding sentinel) */
    for (int32_t i = 1; i < n; i++) {
        int32_t suff_len = (n - 1) - SA[i];
        int32_t rem = suff_len - LCP[i];
        if (rem > 0) out->unique_substrings += (uint64_t)rem;
    }

    int32_t cap = 4096;
    LcpInterval *stack = (LcpInterval *)glorp_malloc((size_t)cap * sizeof(LcpInterval));
    if (!stack) return;
    int32_t sp = 0;

    stack[sp++] = (LcpInterval){ 0, 0, BWT[0], 0 };

    for (int32_t i = 1; i <= n; i++) {
        int32_t cur_lcp = (i < n) ? LCP[i] : 0;
        uint8_t cur_bwt = (i < n) ? BWT[i] : 0;
        int32_t lb = i - 1;

        while (sp > 0 && stack[sp - 1].lcp > cur_lcp) {
            LcpInterval top = stack[--sp];
            int32_t r = i - 1;

            if (top.lcp >= min_len && top.left_diverse) {
                out->maximal_repeat_intervals++;
                int32_t bin = (top.lcp - min_len) >> 5;
                if (bin > 7) bin = 7;
                out->length_hist[bin]++;

                if (top.lcp > out->longest_repeat_len) {
                    out->longest_repeat_len = top.lcp;
                    out->longest_repeat_pos1 = SA[top.l];
                    out->longest_repeat_pos2 = SA[top.l + 1];
                }

                /* Supermaximal check: no internal LCP > top.lcp inside [top.l + 1 .. r] */
                int is_super = 1;
                for (int32_t k = top.l + 1; k <= r && k < top.l + 16; k++) {
                    if (LCP[k] > top.lcp) {
                        is_super = 0;
                        break;
                    }
                }
                if (is_super) out->supermaximal_repeats++;

                uint64_t rec = ((uint64_t)(uint32_t)top.lcp << 36) |
                               ((uint64_t)(uint32_t)(r - top.l + 1) << 20) |
                               (uint64_t)(uint32_t)SA[top.l];
                out->repeat_hash = glorp_fnv1a64_u64(out->repeat_hash, rec);
            }

            lb = top.l;
            if (sp > 0) {
                if (top.left_diverse || stack[sp - 1].first_bwt != top.first_bwt) {
                    stack[sp - 1].left_diverse = 1;
                }
            }
        }

        if (sp > 0 && stack[sp - 1].lcp == cur_lcp) {
            if (i < n && stack[sp - 1].first_bwt != cur_bwt) {
                stack[sp - 1].left_diverse = 1;
            }
        } else {
            uint8_t init_bwt = BWT[lb];
            uint8_t init_div = (i < n && init_bwt != cur_bwt) ? 1 : 0;
            if (sp < cap) {
                stack[sp++] = (LcpInterval){ lb, cur_lcp, init_bwt, init_div };
            }
        }

        if (i < n && sp > 0) {
            if (stack[sp - 1].first_bwt != cur_bwt) {
                stack[sp - 1].left_diverse = 1;
            }
        }
    }

    glorp_free(stack);
}
