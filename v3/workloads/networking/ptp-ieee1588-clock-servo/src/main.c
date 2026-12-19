#include "ptp.h"

static void make_clock_id(uint8_t out[8], uint8_t tag) {
    out[0] = 0x00; out[1] = 0x1b; out[2] = 0x21; out[3] = 0xff;
    out[4] = 0xfe; out[5] = 0x10; out[6] = 0x00; out[7] = tag;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    ptp_announce_ds_t local_ds;
    memset(&local_ds, 0, sizeof(local_ds));
    local_ds.priority1 = 128;
    local_ds.quality.clock_class = 248;
    local_ds.quality.clock_accuracy = 0xfe;
    local_ds.quality.offset_scaled_log_variance = 0xffffu;
    local_ds.priority2 = 128;
    make_clock_id(local_ds.clock_id, 0x99);
    local_ds.active = true;

    ptp_announce_ds_t masters[4];
    memset(masters, 0, sizeof(masters));
    for (int i = 0; i < 4; i++) {
        masters[i].priority1 = (uint8_t)(120 + i * 2);
        masters[i].quality.clock_class = (uint8_t)(6 + i);
        masters[i].quality.clock_accuracy = (uint8_t)(0x21 + i);
        masters[i].quality.offset_scaled_log_variance = (uint16_t)(0x4000u + i * 100u);
        masters[i].priority2 = 128;
        make_clock_id(masters[i].clock_id, (uint8_t)(0x10 + i));
        masters[i].steps_removed = (uint16_t)(i > 1 ? 1 : 0);
        masters[i].src_port_id = (uint16_t)(i + 1);
        masters[i].announce_rx = 3;
        masters[i].active = true;
    }

    ptp_servo_t servo;
    ptp_servo_init(&servo, 0.35, 0.08);

    uint64_t rng = 0x9e3779b97f4a7c15ULL;
    uint64_t acc = glorp_fnv1a64_init();

    // Simulate physical local oscillator frequency error (+18.5 ppm = 18500 ppb)
    // and slave clock drift steered by PI servo every 125ms (8 Hz PTP Sync).
    double local_clock_ns = 42000.0; // initial 42 us phase error
    double true_drift_ppb = 18500.0;
    int64_t master_time_ns = 1000000000LL;
    int64_t one_way_delay_ns = 14500LL;

    for (int step = 0; step < 1200; step++) {
        if (step == 400) {
            // Primary grandmaster 0 fails over; master 1 promoted
            masters[0].active = false;
        } else if (step == 750) {
            // New GPS-locked GM 3 takes over with better clockClass & priority1
            masters[3].priority1 = 100;
            masters[3].quality.clock_class = 6;
            true_drift_ppb = -12400.0;
        }

        bmca_decision_t dec = ptp_run_bmca(&local_ds, masters, 4);
        acc = glorp_fnv1a64_u64(acc, (uint64_t)(uint32_t)dec.master_idx);
        acc = glorp_fnv1a64_u64(acc, (uint64_t)(uint32_t)dec.port_state);

        // Asymmetric jitter from deterministic SplitMix64
        uint64_t r = glorp_splitmix64(&rng);
        int64_t jitter_fwd = (int64_t)(r & 0xffULL) - 128LL;
        int64_t jitter_rev = (int64_t)((r >> 8) & 0xffULL) - 128LL;
        if (step >= 550 && step < 580) {
            jitter_fwd += 2400LL; // transient congestion burst
        }

        int64_t t1 = master_time_ns;
        int64_t t2 = t1 + one_way_delay_ns + jitter_fwd + (int64_t)local_clock_ns;
        int64_t t3 = t2 + 2500000LL;
        int64_t t4 = master_time_ns + 2500000LL + one_way_delay_ns + jitter_rev;

        servo_step_t out = ptp_servo_update(&servo, t1, t2, t3, t4);

        // Advance physical clock over 125ms interval (0.125s * net_ppb = ns drift)
        double net_ppb = true_drift_ppb - servo.freq_ppb;
        local_clock_ns += (net_ppb * 0.125) - (double)out.offset_ns * 0.15;
        master_time_ns += 125000000LL;

        acc = glorp_fnv1a64_u64(acc, (uint64_t)out.offset_ns);
        acc = glorp_fnv1a64_u64(acc, (uint64_t)(int64_t)out.freq_ppb);
        acc = glorp_fnv1a64_u64(acc, (uint64_t)(int64_t)out.dac_step);
        acc = glorp_fnv1a64_u64(acc, servo.locked ? 1ULL : 0ULL);
    }

    return acc;
}
