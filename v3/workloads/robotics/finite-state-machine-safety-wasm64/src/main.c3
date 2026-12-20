module main;

import fault_table;
import fsm;
import mission;

fn bool verify_fsm_invariants() {
    SafetyExecutive ex;
    fsm::exec_init(&ex);

    // 1. Transition BOOT -> IDLE -> ARMED -> TAKEOFF -> CRUISE
    for (uint k = 0; k < 25; k++) {
        TelemetrySample t = mission::nominal_sample();
        if (k == 4) t.cmd = MissionCmd.BIT_PASS;
        if (k == 8) t.cmd = MissionCmd.ARM;
        if (k == 12) t.cmd = MissionCmd.START_TAKEOFF;
        if (k >= 13) t.alt_mm = (int)(k - 12) * 300;
        if (k == 20) t.cmd = MissionCmd.ENTER_CRUISE;
        fsm::exec_step(&ex, &t);
    }
    if (ex.state != SafetyState.AUTONOMOUS_CRUISE) return false;
    if (!ex.motors_enabled || ex.torque_limit_pct != 100) return false;

    // 2. Single-tick GPS glitch must NOT trip DEGRADED_LOITER (debounce = 4)
    {
        TelemetrySample t = mission::nominal_sample();
        t.alt_mm = 3000;
        t.gps_age_ms = 750;
        fsm::exec_step(&ex, &t);
        if (ex.state != SafetyState.AUTONOMOUS_CRUISE) return false;
    }

    // 3. Hardware E-stop immediately forces ESTOP_LATCHED with motors killed in 1 tick
    {
        TelemetrySample t = mission::nominal_sample();
        t.alt_mm = 3000;
        t.hw_estop_pin = true;
        fsm::exec_step(&ex, &t);
        if (ex.state != SafetyState.ESTOP_LATCHED) return false;
        if (ex.motors_enabled || ex.torque_limit_pct != 0) return false;
    }

    // 4. Attempting ARM while ESTOP_LATCHED is active or un-cleared must stay ESTOP_LATCHED
    for (uint k = 0; k < 25; k++) {
        TelemetrySample t = mission::nominal_sample();
        t.cmd = MissionCmd.ARM;
        fsm::exec_step(&ex, &t);
        if (ex.state != SafetyState.ESTOP_LATCHED || ex.motors_enabled) return false;
    }

    // 5. Explicit RESET_LATCH after clear debounce returns to IDLE_DISARMED
    {
        TelemetrySample t = mission::nominal_sample();
        t.cmd = MissionCmd.RESET_LATCH;
        fsm::exec_step(&ex, &t);
        if (ex.state != SafetyState.IDLE_DISARMED) return false;
    }

    return true;
}

fn ulong benchmark() @export("benchmark") {
    if (!verify_fsm_invariants()) return 0xDEAD0001;
    ulong checksum = 14695981039346656037;
    checksum = mission::run_mission_suite(checksum);
    return checksum;
}
