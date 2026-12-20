#include "clearing.h"
#include "string.h"

void clearing_init(ClearingEngine *eng) {
    memset(eng, 0, sizeof(*eng));
}

static bool can_debit(const ClearingEngine *eng, uint16_t bank, int64_t amt) {
    return (eng->balance[bank] + eng->credit_limit[bank]) >= amt;
}

static void settle_tx(ClearingEngine *eng, PaymentTx *tx, TxStatus st) {
    eng->balance[tx->sender] -= tx->amount;
    eng->balance[tx->receiver] += tx->amount;
    eng->obl[tx->sender][tx->receiver] -= tx->amount;
    tx->status = (uint8_t)st;
    switch (st) {
    case TX_SETTLED_RTGS:      eng->settled_rtgs += tx->amount; break;
    case TX_SETTLED_BILATERAL: eng->settled_bilateral += tx->amount; break;
    case TX_SETTLED_CYCLE:     eng->settled_cycle += tx->amount; break;
    case TX_SETTLED_LSM:       eng->settled_lsm += tx->amount; break;
    default: break;
    }
}

void clearing_submit(ClearingEngine *eng, uint16_t sender, uint16_t receiver, int64_t amount, uint8_t priority, uint16_t tick) {
    if (sender == receiver || amount <= 0 || sender >= CL_NUM_BANKS || receiver >= CL_NUM_BANKS) return;

    /* Urgent instructions try immediate RTGS settlement if FIFO head-of-line isn't blocked */
    if (priority == 0 && can_debit(eng, sender, amount)) {
        eng->balance[sender] -= amount;
        eng->balance[receiver] += amount;
        eng->settled_rtgs += amount;
        return;
    }

    if (eng->queue_len < CL_MAX_QUEUE) {
        PaymentTx *tx = &eng->queue[eng->queue_len++];
        tx->id = eng->queue_len;
        tx->sender = sender;
        tx->receiver = receiver;
        tx->amount = amount;
        tx->priority = priority;
        tx->status = TX_QUEUED;
        tx->tick = tick;
        eng->obl[sender][receiver] += amount;
    }
}

uint32_t clearing_run_rtgs_pass(ClearingEngine *eng) {
    uint32_t settled = 0;
    bool progress = true;
    while (progress) {
        progress = false;
        for (uint32_t i = 0; i < eng->queue_len; i++) {
            PaymentTx *tx = &eng->queue[i];
            if (tx->status != TX_QUEUED) continue;
            if (can_debit(eng, tx->sender, tx->amount)) {
                settle_tx(eng, tx, TX_SETTLED_RTGS);
                settled++;
                progress = true;
            }
        }
    }
    return settled;
}

uint32_t clearing_run_bilateral_offset(ClearingEngine *eng) {
    uint32_t settled = 0;
    for (uint16_t i = 0; i < CL_NUM_BANKS; i++) {
        for (uint16_t j = (uint16_t)(i + 1u); j < CL_NUM_BANKS; j++) {
            if (eng->obl[i][j] <= 0 || eng->obl[j][i] <= 0) continue;

            /* Attempt to match pairs of queued payments between i->j and j->i */
            for (uint32_t a = 0; a < eng->queue_len; a++) {
                PaymentTx *txA = &eng->queue[a];
                if (txA->status != TX_QUEUED || txA->sender != i || txA->receiver != j) continue;

                for (uint32_t b = 0; b < eng->queue_len; b++) {
                    PaymentTx *txB = &eng->queue[b];
                    if (txB->status != TX_QUEUED || txB->sender != j || txB->receiver != i) continue;

                    int64_t net_i = txB->amount - txA->amount; /* change to i */
                    int64_t net_j = txA->amount - txB->amount; /* change to j */
                    if ((eng->balance[i] + eng->credit_limit[i] + net_i) >= 0 &&
                        (eng->balance[j] + eng->credit_limit[j] + net_j) >= 0) {
                        settle_tx(eng, txA, TX_SETTLED_BILATERAL);
                        settle_tx(eng, txB, TX_SETTLED_BILATERAL);
                        settled += 2;
                        break;
                    }
                }
            }
        }
    }
    return settled;
}

/* Find a directed cycle in the residual obligation graph starting at start_node */
static bool find_cycle_dfs(
    const ClearingEngine *eng,
    uint16_t u,
    uint16_t start_node,
    uint8_t state[CL_NUM_BANKS],
    uint16_t path[CL_NUM_BANKS],
    uint32_t depth,
    uint32_t *cycle_len
) {
    state[u] = 1; /* visiting */
    path[depth] = u;

    for (uint16_t v = 0; v < CL_NUM_BANKS; v++) {
        if (eng->obl[u][v] <= 0) continue;
        if (v == start_node && depth >= 2u) {
            *cycle_len = depth + 1u;
            return true;
        }
        if (v > start_node && state[v] == 0) {
            if (find_cycle_dfs(eng, v, start_node, state, path, depth + 1u, cycle_len)) {
                return true;
            }
        }
    }
    state[u] = 2;
    return false;
}

uint32_t clearing_run_cycle_elimination(ClearingEngine *eng) {
    uint32_t total_settled = 0;

    for (uint16_t s = 0; s < CL_NUM_BANKS; s++) {
        uint32_t guard = 0;
        while (guard++ < 16u) {
            uint8_t state[CL_NUM_BANKS];
            uint16_t path[CL_NUM_BANKS];
            memset(state, 0, sizeof(state));
            uint32_t clen = 0;
            if (!find_cycle_dfs(eng, s, s, state, path, 0, &clen)) break;

            /* Find minimum single queued tx or edge bottleneck along the cycle */
            int64_t min_edge = 0x7FFFFFFFFFFFFFFFLL;
            for (uint32_t k = 0; k < clen; k++) {
                uint16_t u = path[k];
                uint16_t v = path[(k + 1u) % clen];
                if (eng->obl[u][v] < min_edge) min_edge = eng->obl[u][v];
            }
            if (min_edge <= 0) break;

            /* Verify if we can settle complete queued instructions or split/offset cycle flow */
            int64_t flow = min_edge;
            for (uint32_t k = 0; k < clen; k++) {
                uint16_t u = path[k];
                uint16_t v = path[(k + 1u) % clen];
                int64_t rem = flow;
                for (uint32_t q = 0; q < eng->queue_len && rem > 0; q++) {
                    PaymentTx *tx = &eng->queue[q];
                    if (tx->status != TX_QUEUED || tx->sender != u || tx->receiver != v) continue;
                    if (tx->amount <= rem) {
                        rem -= tx->amount;
                        settle_tx(eng, tx, TX_SETTLED_CYCLE);
                        total_settled++;
                    } else {
                        /* Partial multilateral offset on the instruction */
                        tx->amount -= rem;
                        eng->obl[u][v] -= rem;
                        eng->balance[u] -= rem;
                        eng->balance[v] += rem;
                        eng->settled_cycle += rem;
                        rem = 0;
                    }
                }
            }
            eng->cycles_cleared++;
        }
    }
    return total_settled;
}

uint32_t clearing_run_lsm_batch(ClearingEngine *eng) {
    /* Whole-queue feasibility LSM: include all queued txs, iteratively drop largest
       outgoing tx of any bank whose net post-settlement balance breaches credit limit */
    bool active[CL_MAX_QUEUE];
    uint32_t active_count = 0;
    for (uint32_t i = 0; i < eng->queue_len; i++) {
        active[i] = (eng->queue[i].status == TX_QUEUED);
        if (active[i]) active_count++;
    }
    if (active_count == 0) return 0;

    int64_t net[CL_NUM_BANKS];
    while (active_count > 0) {
        eng->lsm_rounds++;
        memset(net, 0, sizeof(net));
        for (uint32_t i = 0; i < eng->queue_len; i++) {
            if (!active[i]) continue;
            net[eng->queue[i].sender] -= eng->queue[i].amount;
            net[eng->queue[i].receiver] += eng->queue[i].amount;
        }

        int worst_bank = -1;
        int64_t worst_deficit = 0;
        for (int b = 0; b < CL_NUM_BANKS; b++) {
            int64_t post = eng->balance[b] + eng->credit_limit[b] + net[b];
            if (post < worst_deficit) {
                worst_deficit = post;
                worst_bank = b;
            }
        }
        if (worst_bank < 0) break; /* All participating banks feasible! */

        /* Drop latest/largest queued outgoing instruction from worst_bank */
        int drop_idx = -1;
        int64_t best_amt = -1;
        for (uint32_t i = 0; i < eng->queue_len; i++) {
            if (!active[i]) continue;
            if (eng->queue[i].sender == (uint16_t)worst_bank && eng->queue[i].amount > best_amt) {
                best_amt = eng->queue[i].amount;
                drop_idx = (int)i;
            }
        }
        if (drop_idx < 0) break;
        active[drop_idx] = false;
        active_count--;
    }

    uint32_t settled = 0;
    for (uint32_t i = 0; i < eng->queue_len; i++) {
        if (active[i]) {
            settle_tx(eng, &eng->queue[i], TX_SETTLED_LSM);
            settled++;
        }
    }
    return settled;
}
