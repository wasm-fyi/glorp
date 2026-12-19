#include "music.h"

typedef struct {
    uint8_t seq[MAX_STEPS][MAX_STEPS];
    uint8_t len[MAX_STEPS];
} BjorklundState;

__attribute__((noinline))
static void bjorklund_step_tail(BjorklundState *st, int32_t counts, int32_t rem) {
    if (rem <= 1 || counts <= 0) {
        return;
    }
    int32_t pairs = (counts < rem) ? counts : rem;
    for (int32_t i = 0; i < pairs; i++) {
        int32_t src = counts + i;
        uint8_t dl = st->len[i];
        uint8_t sl = st->len[src];
        for (uint8_t k = 0; k < sl && (dl + k) < MAX_STEPS; k++) {
            st->seq[i][dl + k] = st->seq[src][k];
        }
        st->len[i] = (uint8_t)(dl + sl);
    }
    int32_t new_counts = pairs;
    int32_t new_rem = (counts > rem) ? (counts - pairs) : (rem - pairs);
    if (counts <= rem && new_rem > 0) {
        /* Shift remaining tail groups down so active blocks remain contiguous */
        for (int32_t i = 0; i < new_rem; i++) {
            int32_t src = counts + pairs + i;
            int32_t dst = pairs + i;
            st->len[dst] = st->len[src];
            for (uint8_t k = 0; k < st->len[src]; k++) {
                st->seq[dst][k] = st->seq[src][k];
            }
        }
    }
    __attribute__((musttail))
    return bjorklund_step_tail(st, new_counts, new_rem);
}

uint32_t bjorklund_rhythm(int32_t pulses, int32_t steps) {
    if (steps <= 0 || steps > MAX_STEPS) return 0;
    if (pulses <= 0) return 0;
    if (pulses >= steps) {
        return (steps == 32) ? 0xFFFFFFFFu : ((1u << steps) - 1u);
    }

    BjorklundState st;
    for (int32_t i = 0; i < steps; i++) {
        st.seq[i][0] = (i < pulses) ? 1u : 0u;
        st.len[i] = 1u;
    }

    bjorklund_step_tail(&st, pulses, steps - pulses);

    uint32_t mask = 0;
    int32_t bit = 0;
    int32_t total_groups = pulses;
    /* Collect all remaining sequences up to `steps` bits */
    for (int32_t g = 0; g < steps && bit < steps; g++) {
        if (g >= total_groups && st.len[g] == 0) continue;
        for (uint8_t k = 0; k < st.len[g] && bit < steps; k++) {
            if (st.seq[g][k]) {
                mask |= (1u << bit);
            }
            bit++;
        }
    }
    return mask;
}

static inline uint32_t rotl16(uint32_t v, int32_t r) {
    r &= 15;
    return ((v << r) | (v >> (16 - r))) & 0xFFFFu;
}

void generate_percussion_bar(GameMood mood, int32_t bar_idx, uint32_t out_masks[4]) {
    switch (mood) {
        case MOOD_EXPLORE:
            out_masks[0] = bjorklund_rhythm(3, 16);
            out_masks[1] = rotl16(bjorklund_rhythm(2, 16), 4);
            out_masks[2] = bjorklund_rhythm(5, 16);
            out_masks[3] = rotl16(bjorklund_rhythm(3, 16), bar_idx & 3);
            break;
        case MOOD_STEALTH:
            out_masks[0] = bjorklund_rhythm(2, 16);
            out_masks[1] = rotl16(bjorklund_rhythm(3, 16), 6);
            out_masks[2] = bjorklund_rhythm(7, 16);
            out_masks[3] = rotl16(bjorklund_rhythm(4, 16), 2);
            break;
        case MOOD_COMBAT:
            out_masks[0] = bjorklund_rhythm(5, 16);
            out_masks[1] = rotl16(bjorklund_rhythm(4, 16), 4);
            out_masks[2] = bjorklund_rhythm(9, 16);
            out_masks[3] = rotl16(bjorklund_rhythm(5, 16), 3 + (bar_idx & 1));
            break;
        case MOOD_BOSS:
        default:
            out_masks[0] = bjorklund_rhythm(7, 16);
            out_masks[1] = rotl16(bjorklund_rhythm(5, 16), 2);
            out_masks[2] = bjorklund_rhythm(11, 16);
            out_masks[3] = rotl16(bjorklund_rhythm(6, 16), 1 + (bar_idx & 3));
            break;
    }
}
