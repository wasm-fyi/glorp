#include "mdp3_templates.h"
#include <string.h>

void mdp3_state_init(MarketFeedState *st) {
    __builtin_memset(st, 0, sizeof(*st));
    st->expected_pkt_seq = 1;
}

InstrumentState *mdp3_find_or_add_inst(MarketFeedState *st, int32_t security_id) {
    for (uint32_t i = 0; i < st->count; i++) {
        if (st->insts[i].security_id == security_id) {
            return &st->insts[i];
        }
    }
    if (st->count >= MDP3_MAX_INSTRUMENTS) {
        return NULL;
    }
    InstrumentState *inst = &st->insts[st->count++];
    memset(inst, 0, sizeof(*inst));
    inst->security_id = security_id;
    inst->max_depth = MDP3_BOOK_DEPTH;
    return inst;
}

static void apply_book_side(
    PriceLevel *levels,
    int depth,
    uint8_t action,
    int idx,
    int64_t px,
    int32_t qty,
    int32_t num_orders
) {
    if (idx < 0 || idx >= depth) return;

    switch (action) {
    case MD_ACTION_NEW:
        if (idx < depth - 1) {
            __builtin_memmove(&levels[idx + 1], &levels[idx], (size_t)(depth - 1 - idx) * sizeof(PriceLevel));
        }
        levels[idx].price_mantissa = px;
        levels[idx].size = qty;
        levels[idx].order_count = num_orders;
        break;

    case MD_ACTION_CHANGE:
    case MD_ACTION_OVERLAY:
        levels[idx].price_mantissa = px;
        levels[idx].size = qty;
        levels[idx].order_count = num_orders;
        break;

    case MD_ACTION_DELETE:
        if (idx < depth - 1) {
            __builtin_memmove(&levels[idx], &levels[idx + 1], (size_t)(depth - 1 - idx) * sizeof(PriceLevel));
        }
        __builtin_memset(&levels[depth - 1], 0, sizeof(PriceLevel));
        break;

    case MD_ACTION_DELETE_THRU:
        /* Delete levels 0..idx inclusive, shift remaining up */
        if (idx + 1 < depth) {
            int rem = depth - (idx + 1);
            __builtin_memmove(&levels[0], &levels[idx + 1], (size_t)rem * sizeof(PriceLevel));
            __builtin_memset(&levels[rem], 0, (size_t)(idx + 1) * sizeof(PriceLevel));
        } else {
            __builtin_memset(levels, 0, (size_t)depth * sizeof(PriceLevel));
        }
        break;

    case MD_ACTION_DELETE_FROM:
        __builtin_memset(&levels[idx], 0, (size_t)(depth - idx) * sizeof(PriceLevel));
        break;

    default:
        break;
    }
}

void mdp3_apply_book_entry(
    InstrumentState *inst,
    uint8_t action,
    uint8_t entry_type,
    uint8_t level_1based,
    int64_t px,
    int32_t qty,
    int32_t num_orders,
    uint32_t rpt_seq
) {
    int idx = (int)level_1based - 1;
    if (entry_type == '0') {
        apply_book_side(inst->bids, MDP3_BOOK_DEPTH, action, idx, px, qty, num_orders);
    } else if (entry_type == '1') {
        apply_book_side(inst->asks, MDP3_BOOK_DEPTH, action, idx, px, qty, num_orders);
    } else if (entry_type == 'E') {
        apply_book_side(inst->implied_bids, 2, action, idx, px, qty, num_orders);
    } else if (entry_type == 'F') {
        apply_book_side(inst->implied_asks, 2, action, idx, px, qty, num_orders);
    }
    inst->last_rpt_seq = rpt_seq;
    inst->book_updates++;
}
