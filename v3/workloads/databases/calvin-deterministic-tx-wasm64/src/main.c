#include "calvin.h"

static CalvinDb g_db_a;
static CalvinDb g_db_b;
static DeterministicLockTable g_lt;
static TxEntry g_batch[EPOCH_BATCH_SIZE];

static uint64_t verify_calvin_determinism_kat(void) {
    calvin_db_init(&g_db_a, 0x1122334455667788ULL);
    calvin_db_init(&g_db_b, 0x1122334455667788ULL);

    int64_t init_bal = calvin_db_total_balance(&g_db_a);
    uint64_t rng = 0xdeadbeefcafebabeULL;

    for (uint32_t ep = 1; ep <= 4; ep++) {
        calvin_generate_epoch(ep, g_batch, EPOCH_BATCH_SIZE, &rng);
        /* Schedule A: FIFO ready dispatch */
        calvin_run_epoch(&g_db_a, &g_lt, g_batch, EPOCH_BATCH_SIZE, false);
        /* Schedule B: LIFO/reverse ready dispatch on exact same epoch batch */
        calvin_run_epoch(&g_db_b, &g_lt, g_batch, EPOCH_BATCH_SIZE, true);
    }

    if (g_db_a.total_tx_executed != 4u * EPOCH_BATCH_SIZE ||
        g_db_b.total_tx_executed != 4u * EPOCH_BATCH_SIZE) {
        return 0xDEAD4001ULL;
    }
    if (calvin_db_total_balance(&g_db_a) != init_bal ||
        calvin_db_total_balance(&g_db_b) != init_bal) {
        return 0xDEAD4002ULL;
    }
    if (calvin_db_digest(&g_db_a) != calvin_db_digest(&g_db_b)) {
        return 0xDEAD4003ULL;
    }
    return 0;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t err = verify_calvin_determinism_kat();
    if (err != 0) return err;

    calvin_db_init(&g_db_a, 0x9e3779b97f4a7c15ULL);
    int64_t init_bal = calvin_db_total_balance(&g_db_a);
    uint64_t rng = 0x243f6a8885a308d3ULL;
    uint64_t h = glorp_fnv1a64_init();

    for (uint32_t ep = 1; ep <= 16; ep++) {
        calvin_generate_epoch(ep, g_batch, EPOCH_BATCH_SIZE, &rng);
        calvin_run_epoch(&g_db_a, &g_lt, g_batch, EPOCH_BATCH_SIZE, (ep & 1u) != 0);
        h = glorp_fnv1a64_u64(h, calvin_db_digest(&g_db_a));
        h = glorp_fnv1a64_u64(h, (uint64_t)g_lt.shared_coalesced | ((uint64_t)g_lt.exclusive_blocks << 32));
    }

    if (calvin_db_total_balance(&g_db_a) != init_bal) {
        return 0xDEAD4004ULL;
    }

    h = glorp_fnv1a64_u64(h, g_db_a.audit_digest);
    h = glorp_fnv1a64_u64(h, g_db_a.total_tx_executed);
    h = glorp_fnv1a64_u64(h, (uint64_t)g_lt.simd_probes | ((uint64_t)g_db_a.max_oll_depth << 32));
    return h;
}
