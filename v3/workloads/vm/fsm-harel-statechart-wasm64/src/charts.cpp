#include "charts.hpp"

namespace harel {

enum MediaEvents : int16_t {
    ME_POWER = 1,
    ME_PLAY = 2,
    ME_PAUSE = 3,
    ME_STOP = 4,
    ME_FF = 5,
    ME_REW = 6,
    ME_VOL_UP = 7,
    ME_VOL_DN = 8,
    ME_MUTE_TOGGLE = 9,
    ME_EQ_NEXT = 10,
    ME_TICK = 11
};

enum MediaVars {
    MV_BATTERY = 0,
    MV_VOLUME = 1,
    MV_TRACK_POS = 2,
    MV_PAUSE_COUNT = 3
};

static bool media_guard(const StatechartVM& vm, uint16_t gid, const Event&) {
    switch (gid) {
        case 1: return vm.vars[MV_BATTERY] > 0;
        case 2: return vm.vars[MV_VOLUME] < 100;
        case 3: return vm.vars[MV_VOLUME] > 0;
        case 4: return vm.vars[MV_BATTERY] <= 10;
        default: return true;
    }
}

static void media_action(StatechartVM& vm, uint16_t aid, const Event& ev) {
    switch (aid) {
        case 1: vm.vars[MV_VOLUME] += 5; break;
        case 2: vm.vars[MV_VOLUME] -= 5; break;
        case 3: vm.vars[MV_TRACK_POS] += 1; vm.vars[MV_BATTERY] -= 1; break;
        case 4: vm.vars[MV_TRACK_POS] += 4; vm.vars[MV_BATTERY] -= 2; break;
        case 5: if (vm.vars[MV_TRACK_POS] >= 3) vm.vars[MV_TRACK_POS] -= 3; vm.vars[MV_BATTERY] -= 2; break;
        case 6: vm.vars[MV_PAUSE_COUNT] += 1; break;
        case 7: vm.vars[MV_BATTERY] = 100; break;
        case 8: vm.vars[MV_VOLUME] = (ev.param > 0) ? ev.param : 40; break;
        case 9:
            // Raise internal pause when battery hits low threshold
            if (vm.vars[MV_BATTERY] <= 10) vm.enqueue_event(ME_PAUSE);
            break;
        default: break;
    }
}

uint64_t run_media_player_chart(StatechartVM& vm) {
    vm.reset(media_guard, media_action);
    vm.vars[MV_BATTERY] = 80;
    vm.vars[MV_VOLUME] = 35;

    int16_t root = vm.add_state(-1, SK_COMPOSITE);
    int16_t standby = vm.add_state(root, SK_BASIC, 7);
    int16_t active_par = vm.add_state(root, SK_PARALLEL);
    vm.set_initial(root, standby);

    // Region 1: Transport
    int16_t r_trans = vm.add_state(active_par, SK_COMPOSITE);
    int16_t stopped = vm.add_state(r_trans, SK_BASIC);
    int16_t playing = vm.add_state(r_trans, SK_COMPOSITE);
    int16_t paused  = vm.add_state(r_trans, SK_BASIC, 6);
    vm.set_initial(r_trans, stopped);

    int16_t norm = vm.add_state(playing, SK_BASIC);
    int16_t ff   = vm.add_state(playing, SK_BASIC);
    int16_t rew  = vm.add_state(playing, SK_BASIC);
    vm.set_initial(playing, norm);

    // Region 2: Audio & EQ
    int16_t r_audio = vm.add_state(active_par, SK_COMPOSITE);
    int16_t unmuted = vm.add_state(r_audio, SK_COMPOSITE);
    int16_t muted   = vm.add_state(r_audio, SK_BASIC);
    vm.set_initial(r_audio, unmuted);

    int16_t eq_flat = vm.add_state(unmuted, SK_BASIC);
    int16_t eq_rock = vm.add_state(unmuted, SK_BASIC);
    int16_t eq_jazz = vm.add_state(unmuted, SK_BASIC);
    vm.set_initial(unmuted, eq_flat);

    // Transitions
    vm.add_transition(standby, active_par, ME_POWER, 1, 8, TK_EXTERNAL, HK_SHALLOW);
    vm.add_transition(active_par, standby, ME_POWER);

    vm.add_transition(stopped, playing, ME_PLAY, 1);
    vm.add_transition(playing, stopped, ME_STOP);
    vm.add_transition(playing, paused, ME_PAUSE);
    // Resume from paused into Playing via SHALLOW history!
    vm.add_transition(paused, playing, ME_PLAY, 1, 0, TK_EXTERNAL, HK_SHALLOW);
    vm.add_transition(paused, stopped, ME_STOP);

    vm.add_transition(norm, ff, ME_FF);
    vm.add_transition(ff, norm, ME_PLAY);
    vm.add_transition(norm, rew, ME_REW);
    vm.add_transition(rew, norm, ME_PLAY);
    vm.add_transition(ff, rew, ME_REW);
    vm.add_transition(rew, ff, ME_FF);

    // Internal transitions on active states
    vm.add_transition(norm, norm, ME_TICK, 1, 3, TK_INTERNAL);
    vm.add_transition(ff, ff, ME_TICK, 1, 4, TK_INTERNAL);
    vm.add_transition(rew, rew, ME_TICK, 1, 5, TK_INTERNAL);
    vm.add_transition(playing, playing, ME_TICK, 4, 9, TK_INTERNAL); // low-battery internal trigger

    vm.add_transition(unmuted, unmuted, ME_VOL_UP, 2, 1, TK_INTERNAL);
    vm.add_transition(unmuted, unmuted, ME_VOL_DN, 3, 2, TK_INTERNAL);
    vm.add_transition(unmuted, muted, ME_MUTE_TOGGLE);
    vm.add_transition(muted, unmuted, ME_MUTE_TOGGLE, 0, 0, TK_EXTERNAL, HK_SHALLOW);

    vm.add_transition(eq_flat, eq_rock, ME_EQ_NEXT);
    vm.add_transition(eq_rock, eq_jazz, ME_EQ_NEXT);
    vm.add_transition(eq_jazz, eq_flat, ME_EQ_NEXT);

    vm.start();
    if (!vm.is_active(standby) || !vm.check_invariants()) return 0ULL;

    // Power on -> Stopped & Flat, Play -> FastFwd -> Pause -> Verify resume returns to FastFwd!
    vm.enqueue_event(ME_POWER, 50);
    vm.enqueue_event(ME_PLAY);
    vm.enqueue_event(ME_FF);
    vm.enqueue_event(ME_EQ_NEXT); // eq_rock
    vm.enqueue_event(ME_VOL_UP);
    vm.enqueue_event(ME_TICK);
    vm.process_all();
    if (!vm.is_active(ff) || !vm.is_active(eq_rock) || !vm.check_invariants()) return 0ULL;

    vm.enqueue_event(ME_PAUSE);
    vm.enqueue_event(ME_MUTE_TOGGLE);
    vm.process_all();
    if (!vm.is_active(paused) || !vm.is_active(muted) || !vm.check_invariants()) return 0ULL;

    // Shallow history resume MUST return directly to FastFwd (ff) and eq_rock!
    vm.enqueue_event(ME_PLAY);
    vm.enqueue_event(ME_MUTE_TOGGLE);
    vm.process_all();
    if (!vm.is_active(ff) || !vm.is_active(eq_rock) || !vm.check_invariants()) return 0ULL;

    // Deterministic event storm
    static const int16_t seq[] = {
        ME_TICK, ME_VOL_UP, ME_EQ_NEXT, ME_REW, ME_TICK, ME_PAUSE, ME_MUTE_TOGGLE,
        ME_PLAY, ME_MUTE_TOGGLE, ME_FF, ME_TICK, ME_VOL_DN, ME_STOP, ME_POWER,
        ME_POWER, ME_PLAY, ME_TICK, ME_EQ_NEXT
    };
    for (int round = 0; round < 20; ++round) {
        for (uint32_t i = 0; i < sizeof(seq) / sizeof(seq[0]); ++i) {
            int16_t ev = seq[(i + static_cast<uint32_t>(round)) % (sizeof(seq) / sizeof(seq[0]))];
            vm.enqueue_event(ev, 45);
            vm.process_all();
            if (!vm.check_invariants()) return 0ULL;
        }
    }

    return vm.hash_state(0x9E3779B97F4A7C15ULL);
}

enum ReactorEvents : int16_t {
    RE_BOOT = 1,
    RE_IGNITE = 2,
    RE_BOOST = 3,
    RE_CRUISE = 4,
    RE_OVERHEAT = 5,
    RE_TRIP = 6,
    RE_RECOVER = 7,
    RE_RESUME_DEEP = 8,
    RE_TELEM_SYNC = 9,
    RE_TICK = 10
};

static bool reactor_guard(const StatechartVM& vm, uint16_t gid, const Event&) {
    switch (gid) {
        case 1: return vm.vars[0] < 900; // temp < 900
        case 2: return vm.vars[0] >= 750;
        case 3: return vm.vars[1] > 0;   // fuel > 0
        default: return true;
    }
}

static void reactor_action(StatechartVM& vm, uint16_t aid, const Event&) {
    switch (aid) {
        case 1: vm.vars[0] = 300; vm.vars[1] = 500; break;
        case 2: vm.vars[0] += 80; vm.vars[1] -= 10; if (vm.vars[0] >= 750) vm.enqueue_event(RE_OVERHEAT); break;
        case 3: vm.vars[0] += 150; vm.vars[1] -= 25; if (vm.vars[0] >= 750) vm.enqueue_event(RE_OVERHEAT); break;
        case 4: vm.vars[0] -= 120; if (vm.vars[0] < 250) vm.vars[0] = 250; break;
        case 5: vm.enqueue_event(RE_TRIP); break; // Safety Alert cascades internal RE_TRIP!
        case 6: vm.vars[2] += 1; break;
        case 7: vm.vars[3] += 1; break;
        default: break;
    }
}

uint64_t run_reactor_control_chart(StatechartVM& vm) {
    vm.reset(reactor_guard, reactor_action);

    int16_t root = vm.add_state(-1, SK_COMPOSITE);
    int16_t offline = vm.add_state(root, SK_BASIC, 1);
    int16_t online  = vm.add_state(root, SK_PARALLEL);
    int16_t safe_trip = vm.add_state(root, SK_BASIC, 4);
    vm.set_initial(root, offline);

    // Parallel region 1: Propulsion
    int16_t r_prop = vm.add_state(online, SK_COMPOSITE);
    int16_t p_idle = vm.add_state(r_prop, SK_BASIC);
    int16_t p_active = vm.add_state(r_prop, SK_COMPOSITE);
    int16_t p_steady = vm.add_state(p_active, SK_BASIC);
    int16_t p_boost  = vm.add_state(p_active, SK_BASIC);
    vm.set_initial(r_prop, p_idle);
    vm.set_initial(p_active, p_steady);

    // Parallel region 2: Telemetry
    int16_t r_telem = vm.add_state(online, SK_COMPOSITE);
    int16_t t_standby = vm.add_state(r_telem, SK_BASIC);
    int16_t t_stream  = vm.add_state(r_telem, SK_BASIC, 6);
    int16_t t_final   = vm.add_state(r_telem, SK_FINAL);
    vm.set_initial(r_telem, t_standby);

    // Parallel region 3: Safety
    int16_t r_safe = vm.add_state(online, SK_COMPOSITE);
    int16_t s_ok    = vm.add_state(r_safe, SK_BASIC);
    int16_t s_alert = vm.add_state(r_safe, SK_BASIC);
    vm.set_initial(r_safe, s_ok);

    vm.add_transition(offline, online, RE_BOOT);
    vm.add_transition(online, safe_trip, RE_TRIP);
    vm.add_transition(safe_trip, online, RE_RESUME_DEEP, 1, 7, TK_EXTERNAL, HK_DEEP);
    vm.add_transition(safe_trip, offline, RE_RECOVER);

    vm.add_transition(p_idle, p_active, RE_IGNITE, 3);
    vm.add_transition(p_steady, p_boost, RE_BOOST, 1);
    vm.add_transition(p_boost, p_steady, RE_CRUISE);
    vm.add_transition(p_steady, p_steady, RE_TICK, 3, 2, TK_INTERNAL);
    vm.add_transition(p_boost, p_boost, RE_TICK, 3, 3, TK_INTERNAL);

    vm.add_transition(t_standby, t_stream, RE_TELEM_SYNC);
    vm.add_transition(t_stream, t_final, RE_BOOST);
    vm.add_transition(t_final, t_standby, -1); // completion transition!

    vm.add_transition(s_ok, s_alert, RE_OVERHEAT, 2, 5);
    vm.add_transition(s_alert, s_ok, RE_RECOVER);

    vm.start();
    if (!vm.is_active(offline) || !vm.check_invariants()) return 0ULL;

    vm.enqueue_event(RE_BOOT);
    vm.enqueue_event(RE_IGNITE);
    vm.enqueue_event(RE_TELEM_SYNC);
    vm.enqueue_event(RE_BOOST); // moves p_steady->p_boost AND t_stream->t_final -> completion to t_standby!
    vm.process_all();
    if (!vm.is_active(p_boost) || !vm.is_active(t_standby) || !vm.check_invariants()) return 0ULL;

    // Drive temperature up to trigger overheat -> s_alert entry -> internal RE_TRIP -> safe_trip!
    for (int i = 0; i < 6; ++i) {
        vm.enqueue_event(RE_TICK);
        vm.process_all();
        if (!vm.check_invariants()) return 0ULL;
    }
    if (!vm.is_active(safe_trip)) return 0ULL;

    // Deep history resume should restore p_active -> p_boost!
    vm.enqueue_event(RE_RESUME_DEEP);
    vm.process_all();
    if (!vm.is_active(p_boost) || !vm.check_invariants()) return 0ULL;

    // More cycles
    for (int r = 0; r < 15; ++r) {
        vm.enqueue_event(RE_CRUISE);
        vm.enqueue_event(RE_TICK);
        vm.enqueue_event(RE_TELEM_SYNC);
        vm.enqueue_event(RE_BOOST);
        vm.enqueue_event(RE_TICK);
        vm.enqueue_event(RE_TICK);
        vm.enqueue_event(RE_RESUME_DEEP);
        vm.enqueue_event(RE_RECOVER);
        vm.enqueue_event(RE_BOOT);
        vm.process_all();
        if (!vm.check_invariants()) return 0ULL;
    }

    return vm.hash_state(0x243F6A8885A308D3ULL);
}

} // namespace harel
