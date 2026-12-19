#include "rollback.h"
#include "glorp_shim.h"

static uint16_t synth_player_input(uint64_t *rng, uint32_t frame, int32_t pid) {
    uint64_t r = glorp_splitmix64(rng);
    uint16_t inp = 0;
    uint32_t phase = (frame + (uint32_t)pid * 17u) % 24u;
    if (phase < 9u) {
        inp |= (pid == 0) ? INP_RIGHT : INP_LEFT;
    } else if (phase < 14u) {
        inp |= (pid == 0) ? INP_LEFT : INP_RIGHT;
    }
    if ((r & 31u) == 0u) inp |= INP_UP;
    if ((r & 15u) == 3u) inp |= INP_LIGHT;
    if ((r & 31u) == 7u) inp |= INP_HEAVY;
    if ((r & 63u) == 11u) inp |= INP_SPECIAL;
    if ((r & 63u) == 19u) inp |= INP_DASH;
    return inp;
}

__attribute__((noinline))
static void resim_tail(GameState *gs, uint32_t f, uint32_t target_frame,
                       const uint16_t *in0, const uint16_t *in1,
                       uint64_t *fnv_log) {
    if (f > target_frame) return;
    game_step(gs, in0[f], in1[f]);
    uint64_t fnv = game_state_fnv(gs);
    fnv_log[f] = fnv;
    int32_t slot = (int32_t)(f & (RING_CAPACITY - 1));
    rb_save_snapshot(slot, gs, (int32_t)sizeof(GameState),
                     (uint32_t)fnv, (uint32_t)(fnv >> 32));
    __attribute__((musttail))
    return resim_tail(gs, f + 1, target_frame, in0, in1, fnv_log);
}

RollbackSummary run_rollback_match(uint64_t seed, uint32_t num_frames,
                                     int32_t base_delay, int32_t jitter_mask) {
    rb_snapshot_reset();

    uint16_t *true_in0 = (uint16_t *)glorp_malloc((size_t)(num_frames + 1) * sizeof(uint16_t));
    uint16_t *true_in1 = (uint16_t *)glorp_malloc((size_t)(num_frames + 1) * sizeof(uint16_t));
    uint16_t *pred_in1 = (uint16_t *)glorp_malloc((size_t)(num_frames + 1) * sizeof(uint16_t));
    uint8_t  *confirmed = (uint8_t *)glorp_malloc((size_t)(num_frames + 1));
    uint64_t *ref_fnv = (uint64_t *)glorp_malloc((size_t)(num_frames + 1) * sizeof(uint64_t));
    uint64_t *rb_fnv  = (uint64_t *)glorp_malloc((size_t)(num_frames + 1) * sizeof(uint64_t));

    uint64_t r0 = seed ^ 0x1111222233334444ULL;
    uint64_t r1 = seed ^ 0x5555666677778888ULL;
    uint64_t net_rng = seed ^ 0x9999AAAABBBBCCCCULL;

    for (uint32_t f = 0; f <= num_frames; f++) {
        true_in0[f] = synth_player_input(&r0, f, 0);
        true_in1[f] = synth_player_input(&r1, f, 1);
        pred_in1[f] = 0;
        confirmed[f] = 0;
    }

    /* 1. Ground-truth zero-latency reference execution */
    GameState ref_gs;
    game_init(&ref_gs, seed);
    ref_fnv[0] = game_state_fnv(&ref_gs);
    for (uint32_t f = 1; f <= num_frames; f++) {
        game_step(&ref_gs, true_in0[f], true_in1[f]);
        ref_fnv[f] = game_state_fnv(&ref_gs);
    }

    /* 2. GGPO-style rollback execution with delayed/jittered remote inputs */
    GameState gs;
    game_init(&gs, seed);
    rb_fnv[0] = game_state_fnv(&gs);
    rb_save_snapshot(0, &gs, (int32_t)sizeof(GameState),
                     (uint32_t)rb_fnv[0], (uint32_t)(rb_fnv[0] >> 32));
    confirmed[0] = 1;

    uint32_t rollbacks = 0;
    uint32_t resim_frames = 0;
    uint32_t last_confirmed_p1 = 0;

    for (uint32_t f = 1; f <= num_frames; f++) {
        /* Receive delayed remote packets from up to `base_delay + jitter` frames ago */
        int32_t jitter = (int32_t)(glorp_splitmix64(&net_rng) & (uint64_t)jitter_mask);
        int32_t arrive_upto = (int32_t)f - (base_delay + jitter);
        int32_t earliest_mispred = -1;

        for (int32_t k = (int32_t)last_confirmed_p1 + 1; k <= arrive_upto; k++) {
            if (k >= 1 && !confirmed[k]) {
                confirmed[k] = 1;
                if (pred_in1[k] != true_in1[k]) {
                    pred_in1[k] = true_in1[k];
                    if (earliest_mispred < 0 || k < earliest_mispred) {
                        earliest_mispred = k;
                    }
                }
                last_confirmed_p1 = (uint32_t)k;
            }
        }

        if (earliest_mispred > 0) {
            /* Clamp rollback window to RING_CAPACITY - 1 frames */
            uint32_t rb_start = (uint32_t)earliest_mispred;
            if (f > rb_start && (f - rb_start) >= RING_CAPACITY) {
                rb_start = f - (RING_CAPACITY - 1);
            }
            uint32_t snap_frame = rb_start - 1;
            int32_t slot = (int32_t)(snap_frame & (RING_CAPACITY - 1));
            rb_load_snapshot(slot, &gs, (int32_t)sizeof(GameState));
            rollbacks++;
            resim_frames += (f - rb_start);
            /* Propagate last known confirmed input into unconfirmed future predictions */
            uint16_t latest_inp = pred_in1[last_confirmed_p1];
            for (uint32_t u = last_confirmed_p1 + 1; u < f; u++) {
                if (!confirmed[u]) pred_in1[u] = latest_inp;
            }
            resim_tail(&gs, rb_start, f - 1, true_in0, pred_in1, rb_fnv);
        }

        /* Predict current frame input from last confirmed frame */
        pred_in1[f] = pred_in1[last_confirmed_p1];
        game_step(&gs, true_in0[f], pred_in1[f]);
        rb_fnv[f] = game_state_fnv(&gs);
        int32_t slot = (int32_t)(f & (RING_CAPACITY - 1));
        rb_save_snapshot(slot, &gs, (int32_t)sizeof(GameState),
                         (uint32_t)rb_fnv[f], (uint32_t)(rb_fnv[f] >> 32));
    }

    /* Final drain: confirm remaining tail frames and roll back once to resolve tail */
    int32_t tail_mispred = -1;
    for (uint32_t k = last_confirmed_p1 + 1; k <= num_frames; k++) {
        if (!confirmed[k]) {
            confirmed[k] = 1;
            if (pred_in1[k] != true_in1[k]) {
                pred_in1[k] = true_in1[k];
                if (tail_mispred < 0) tail_mispred = (int32_t)k;
            }
        }
    }
    if (tail_mispred > 0) {
        uint32_t rb_start = (uint32_t)tail_mispred;
        uint32_t snap_frame = rb_start - 1;
        int32_t slot = (int32_t)(snap_frame & (RING_CAPACITY - 1));
        rb_load_snapshot(slot, &gs, (int32_t)sizeof(GameState));
        rollbacks++;
        resim_frames += (num_frames - rb_start + 1);
        resim_tail(&gs, rb_start, num_frames, true_in0, pred_in1, rb_fnv);
    }

    /* Verify bit-exact match across all frames and verify Wasm 3.0 exception desync detector */
    uint32_t desyncs = 0;
    for (uint32_t f = 0; f <= num_frames; f++) {
        if (rb_fnv[f] != ref_fnv[f]) desyncs++;
    }

    int32_t last_slot = (int32_t)(num_frames & (RING_CAPACITY - 1));
    int32_t exn_clean = rb_verify_slot_exn(last_slot, &gs, (int32_t)(sizeof(GameState) / 4));
    if (exn_clean != 0) desyncs++;

    /* Inject synthetic 1-bit desync into scratch copy to exercise try_table/throw catcher */
    GameState tampered = gs;
    tampered.p[0].x ^= 1;
    int32_t audit_caught = rb_verify_slot_exn(last_slot, &tampered, (int32_t)(sizeof(GameState) / 4));

    uint64_t final_fnv = rb_fnv[num_frames];

    glorp_free(rb_fnv);
    glorp_free(ref_fnv);
    glorp_free(confirmed);
    glorp_free(pred_in1);
    glorp_free(true_in1);
    glorp_free(true_in0);

    RollbackSummary sum = {
        .rollbacks = rollbacks,
        .resim_frames = resim_frames,
        .desyncs = desyncs,
        .audit_caught = (uint32_t)audit_caught,
        .final_fnv = final_fnv,
    };
    return sum;
}
