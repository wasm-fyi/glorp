module mission;

import fsm;
import fault_table;

fn ulong fnv1a64_u32(ulong h, uint v) {
    for (uint s = 0; s < 32; s += 8) {
        h ^= (ulong)((v >> s) & 0xFF);
        h *= 1099511628211;
    }
    return h;
}

fn TelemetrySample nominal_sample() {
    TelemetrySample t;
    t.cmd = MissionCmd.NONE;
    t.imu_age_ms = 2;
    t.gps_age_ms = 20;
    t.comms_age_ms = 40;
    t.lidar_age_ms = 10;
    t.heartbeat_age_ms = 5;
    t.batt_mv = 24200;
    t.max_phase_ma = 12000;
    t.roll_mdeg = 1200;
    t.pitch_mdeg = -800;
    t.alt_mm = 0;
    t.pos_radial_mm = 1500;
    t.hw_estop_pin = false;
    t.actuator_stalled = false;
    return t;
}

fn ulong hash_exec_state(ulong h, SafetyExecutive* ex) {
    h = fnv1a64_u32(h, (uint)ex.state);
    h = fnv1a64_u32(h, ex.faults.latched_flags);
    h = fnv1a64_u32(h, ex.transition_count);
    h = fnv1a64_u32(h, (ex.motors_enabled ? 1u : 0u) | (ex.torque_limit_pct << 8));
    return h;
}

fn ulong run_mission_suite(ulong h) {
    SafetyExecutive ex;

    // Scenario A: Nominal mission with transient GPS glitch (< debounce -> ignored) & controlled landing
    fsm::exec_init(&ex);
    for (uint tick = 0; tick < 120; tick++) {
        TelemetrySample t = nominal_sample();
        if (tick == 5) t.cmd = MissionCmd.BIT_PASS;
        if (tick == 10) t.cmd = MissionCmd.ARM;
        if (tick == 15) t.cmd = MissionCmd.START_TAKEOFF;
        if (tick >= 16 && tick < 30) t.alt_mm = (int)(tick - 15) * 300;
        if (tick >= 30 && tick < 85) t.alt_mm = 4500;
        if (tick == 25) t.cmd = MissionCmd.ENTER_CRUISE;

        // 2-tick transient GPS glitch (assert_debounce = 4 -> must NOT trip!)
        if (tick == 40 || tick == 41) t.gps_age_ms = 650;

        if (tick == 85) t.cmd = MissionCmd.REQUEST_LAND;
        if (tick >= 86) {
            int rem = 4500 - (int)(tick - 85) * 220;
            t.alt_mm = rem > 0 ? rem : 0;
        }

        fsm::exec_step(&ex, &t);
        h = hash_exec_state(h, &ex);
    }

    // Scenario B: Sustained comms timeout -> DEGRADED_LOITER -> escalation to SAFE_LAND -> touchdown
    fsm::exec_init(&ex);
    for (uint tick = 0; tick < 140; tick++) {
        TelemetrySample t = nominal_sample();
        if (tick == 4) t.cmd = MissionCmd.BIT_PASS;
        if (tick == 8) t.cmd = MissionCmd.ARM;
        if (tick == 12) t.cmd = MissionCmd.START_TAKEOFF;
        if (tick >= 13 && tick < 25) t.alt_mm = (int)(tick - 12) * 350;
        if (tick >= 25 && tick < 80) t.alt_mm = 4200;
        if (tick == 20) t.cmd = MissionCmd.ENTER_CRUISE;

        // Sustained comms loss from tick 35..95
        if (tick >= 35 && tick <= 95) t.comms_age_ms = 1200;
        if (ex.state == SafetyState.SAFE_LAND && t.alt_mm > 0) {
            int dec = (int)(ex.state_ticks + 1) * 250;
            t.alt_mm = (4200 - dec) > 0 ? (4200 - dec) : 0;
        }
        fsm::exec_step(&ex, &t);
        h = hash_exec_state(h, &ex);
    }

    // Scenario C: Degraded GPS loss followed by clean recovery back to AUTONOMOUS_CRUISE
    fsm::exec_init(&ex);
    for (uint tick = 0; tick < 110; tick++) {
        TelemetrySample t = nominal_sample();
        if (tick == 4) t.cmd = MissionCmd.BIT_PASS;
        if (tick == 8) t.cmd = MissionCmd.ARM;
        if (tick == 12) t.cmd = MissionCmd.START_TAKEOFF;
        if (tick >= 13) t.alt_mm = (tick < 25) ? (int)(tick - 12) * 300 : 3600;
        if (tick == 20) t.cmd = MissionCmd.ENTER_CRUISE;
        if (tick >= 30 && tick <= 42) t.gps_age_ms = 900; // triggers DEGRADED_LOITER (< 25 ticks)
        if (tick == 90) t.cmd = MissionCmd.REQUEST_LAND;
        if (tick >= 91) {
            int rem = 3600 - (int)(tick - 90) * 300;
            t.alt_mm = rem > 0 ? rem : 0;
        }
        fsm::exec_step(&ex, &t);
        h = hash_exec_state(h, &ex);
    }

    // Scenario D: Motor overcurrent + HW E-stop latch -> rejected ARM -> RESET_LATCH -> re-arm
    fsm::exec_init(&ex);
    for (uint tick = 0; tick < 100; tick++) {
        TelemetrySample t = nominal_sample();
        if (tick == 4) t.cmd = MissionCmd.BIT_PASS;
        if (tick == 8) t.cmd = MissionCmd.ARM;
        if (tick == 12) t.cmd = MissionCmd.START_TAKEOFF;
        if (tick >= 13 && tick < 25) t.alt_mm = (int)(tick - 12) * 200;
        if (tick == 22) { t.hw_estop_pin = true; t.max_phase_ma = 52000; }
        if (tick == 30) t.cmd = MissionCmd.ARM; // must remain ESTOP_LATCHED
        if (tick == 65) t.cmd = MissionCmd.RESET_LATCH;
        if (tick == 75) t.cmd = MissionCmd.ARM;
        fsm::exec_step(&ex, &t);
        h = hash_exec_state(h, &ex);
    }

    return h;
}
