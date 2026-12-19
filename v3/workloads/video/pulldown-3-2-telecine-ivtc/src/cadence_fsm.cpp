#include "ivtc.hpp"

void fsm_init(CadenceFSM *fsm) {
    fsm->phase = 0;
    fsm->lock_conf = 0;
    fsm->locked = false;
    fsm->locks_acquired = 0;
    fsm->splice_resets = 0;
    fsm->dropped_dups = 0;
    fsm->deinterlaced_fallbacks = 0;
    fsm->hist_count = 0;
    for (int i = 0; i < 5; i++) {
        fsm->history[i] = {0, 0, 0, 0, 0};
    }
}

CadenceDecision fsm_step(CadenceFSM *fsm, int frame_idx, const FieldMetrics &m) {
    /* Shift 5-frame field metrics history */
    for (int i = 4; i > 0; i--) {
        fsm->history[i] = fsm->history[i - 1];
    }
    fsm->history[0] = m;
    if (fsm->hist_count < 5) fsm->hist_count++;

    if (frame_idx == 0) {
        return {true, MatchMode::CURR_CURR, 0, false};
    }

    /* Duplicate-field detection:
       In 3:2 pulldown (AtAb, BtBb, BtCb, CtDb, DtDb):
         - Phase 2 (BtCb): top_sad ~= 0 (B top repeated!), comb_curr high, comb_prev_top low? Wait:
           At phase 2, prev=(Bt,Bb), curr=(Bt,Cb): prev_bot is Bb, curr_top is Bt -> (Bt, Bb) is clean!
           And curr_top == prev_top (top_sad == 0). So we drop this frame or match (Ct,Cb) next!
         - Phase 3 (CtDb): prev=(Bt,Cb), curr=(Ct,Db): (Ct, Cb) -> (curr_top, prev_bot) is clean C!
         - Phase 4 (DtDb): curr=(Dt,Db) is clean D, and bot_sad == 0 (Db repeated!). */
    const uint32_t dup_thresh = 1800; /* ~0.18 luma/pixel */
    bool top_dup = (m.top_sad < dup_thresh);
    bool bot_dup = (m.bot_sad < dup_thresh);

    if (!fsm->locked) {
        /* Try to lock onto phase 2 (top_dup) or phase 4 (bot_dup) */
        if (top_dup && !bot_dup) {
            fsm->phase = 2;
            fsm->lock_conf++;
            if (fsm->lock_conf >= 1) {
                fsm->locked = true;
                fsm->locks_acquired++;
            }
            /* Phase 2 is (Bt, Cb): Bt was already emitted in frame 1 (Bt, Bb).
               Skip duplicate Bt? Actually wait until phase 3 to emit C = (Ct, Cb)! */
            fsm->dropped_dups++;
            return {false, MatchMode::CURR_CURR, fsm->phase, fsm->locked};
        }
        if (bot_dup && !top_dup) {
            fsm->phase = 4;
            fsm->lock_conf++;
            if (fsm->lock_conf >= 1) {
                fsm->locked = true;
                fsm->locks_acquired++;
            }
            return {true, MatchMode::CURR_CURR, fsm->phase, fsm->locked};
        }
        /* Not locked yet: pick best non-combed field match or deinterlace if all combed */
        if (m.comb_curr <= m.comb_prev_top && m.comb_curr <= m.comb_prev_bot) {
            if (m.comb_curr > 4500) {
                fsm->deinterlaced_fallbacks++;
                return {true, MatchMode::DEINTERLACE, fsm->phase, false};
            }
            return {true, MatchMode::CURR_CURR, fsm->phase, false};
        } else if (m.comb_prev_bot < m.comb_prev_top) {
            return {true, MatchMode::PREV_BOT, fsm->phase, false};
        } else {
            return {true, MatchMode::PREV_TOP, fsm->phase, false};
        }
    }

    /* Locked state: advance 5-phase cadence and verify expected signatures */
    int expected_phase = (fsm->phase + 1) % 5;
    bool anomaly = false;
    if (expected_phase == 2 && !top_dup) anomaly = true;
    if (expected_phase == 4 && !bot_dup) anomaly = true;
    if ((expected_phase == 0 || expected_phase == 1) && (top_dup || bot_dup)) anomaly = true;

    if (anomaly) {
        /* Cadence splice detected! Unlock and re-acquire cleanly */
        fsm->locked = false;
        fsm->lock_conf = 0;
        fsm->splice_resets++;
        if (m.comb_curr > 4500 && m.comb_prev_bot > 4500 && m.comb_prev_top > 4500) {
            fsm->deinterlaced_fallbacks++;
            return {true, MatchMode::DEINTERLACE, expected_phase, false};
        }
        if (m.comb_prev_bot < m.comb_curr && m.comb_prev_bot < m.comb_prev_top) {
            return {true, MatchMode::PREV_BOT, expected_phase, false};
        }
        return {true, MatchMode::CURR_CURR, expected_phase, false};
    }

    fsm->phase = expected_phase;
    switch (fsm->phase) {
        case 0: /* At, Ab -> progressive A */
        case 1: /* Bt, Bb -> progressive B */
        case 4: /* Dt, Db -> progressive D */
            return {true, MatchMode::CURR_CURR, fsm->phase, true};
        case 2: /* Bt, Cb -> Bt is dup of frame 1; drop & hold Cb for phase 3 */
            fsm->dropped_dups++;
            return {false, MatchMode::CURR_CURR, fsm->phase, true};
        case 3: /* Ct, Db -> pair Ct with prev_bot Cb -> progressive C */
            return {true, MatchMode::PREV_BOT, fsm->phase, true};
        default:
            return {true, MatchMode::CURR_CURR, fsm->phase, true};
    }
}
