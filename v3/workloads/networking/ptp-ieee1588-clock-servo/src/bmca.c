#include "ptp.h"

static int cmp_clock_id(const uint8_t a[8], const uint8_t b[8]) {
    for (int i = 0; i < 8; i++) {
        if (a[i] < b[i]) return -1;
        if (a[i] > b[i]) return 1;
    }
    return 0;
}

/* IEEE 1588-2008 Section 9.3.4 dataset comparison: returns <0 if A is better than B. */
static int ptp_dataset_cmp(const ptp_announce_ds_t *a, const ptp_announce_ds_t *b) {
    if (a->priority1 != b->priority1)
        return (int)a->priority1 - (int)b->priority1;
    if (a->quality.clock_class != b->quality.clock_class)
        return (int)a->quality.clock_class - (int)b->quality.clock_class;
    if (a->quality.clock_accuracy != b->quality.clock_accuracy)
        return (int)a->quality.clock_accuracy - (int)b->quality.clock_accuracy;
    if (a->quality.offset_scaled_log_variance != b->quality.offset_scaled_log_variance)
        return (int)a->quality.offset_scaled_log_variance - (int)b->quality.offset_scaled_log_variance;
    if (a->priority2 != b->priority2)
        return (int)a->priority2 - (int)b->priority2;

    int id_cmp = cmp_clock_id(a->clock_id, b->clock_id);
    if (id_cmp != 0) return id_cmp;

    if (a->steps_removed != b->steps_removed)
        return (int)a->steps_removed - (int)b->steps_removed;
    if (a->src_port_id != b->src_port_id)
        return (int)a->src_port_id - (int)b->src_port_id;
    return 0;
}

__attribute__((noinline))
bmca_decision_t ptp_run_bmca(const ptp_announce_ds_t *local_ds,
                             const ptp_announce_ds_t *foreign,
                             int count) {
    int best_idx = -1;
    for (int i = 0; i < count; i++) {
        if (!foreign[i].active || foreign[i].announce_rx < 2) continue;
        if (best_idx < 0 || ptp_dataset_cmp(&foreign[i], &foreign[best_idx]) < 0) {
            best_idx = i;
        }
    }

    bmca_decision_t dec;
    if (best_idx < 0) {
        dec.master_idx = -1;
        dec.port_state = PTP_STATE_MASTER;
        return dec;
    }

    int cmp_local = ptp_dataset_cmp(&foreign[best_idx], local_ds);
    if (cmp_local < 0) {
        dec.master_idx = best_idx;
        dec.port_state = PTP_STATE_SLAVE;
    } else if (cmp_local == 0) {
        dec.master_idx = best_idx;
        dec.port_state = PTP_STATE_PASSIVE;
    } else {
        dec.master_idx = -1;
        dec.port_state = PTP_STATE_MASTER;
    }
    return dec;
}
