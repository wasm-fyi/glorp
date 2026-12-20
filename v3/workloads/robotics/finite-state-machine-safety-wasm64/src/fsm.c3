module fsm;

import fault_table;

enum SafetyState : uint {
    BOOT_BIT,
    IDLE_DISARMED,
    ARMED_GROUND,
    TAKEOFF,
    AUTONOMOUS_CRUISE,
    DEGRADED_LOITER,
    SAFE_LAND,
    ESTOP_LATCHED,
}

enum MissionCmd : uint {
    NONE,
    BIT_PASS,
    ARM,
    DISARM,
    START_TAKEOFF,
    ENTER_CRUISE,
    REQUEST_LAND,
    RESET_LATCH,
}

enum GuardKind : uint {
    NONE,
    ALT_AIRBORNE,       // alt_mm >= 1500
    ALT_TOUCHDOWN,      // alt_mm <= 120
    BATT_OK,            // batt_mv >= 21600
    DEGRADED_ESCALATE,  // dwell_ticks >= 25 while still degraded
    ALL_FAULTS_CLEAR,   // latched_flags == 0
}

struct TelemetrySample {
    MissionCmd cmd;
    uint imu_age_ms;
    uint gps_age_ms;
    uint comms_age_ms;
    uint lidar_age_ms;
    uint heartbeat_age_ms;
    uint batt_mv;
    uint max_phase_ma;
    int roll_mdeg;
    int pitch_mdeg;
    int alt_mm;
    int pos_radial_mm;
    bool hw_estop_pin;
    bool actuator_stalled;
}

struct TransitionRule {
    SafetyState from;
    uint cmd_mask;            // bitmask of MissionCmd (0xFFFFFFFF = any)
    uint req_fault_any;       // if != 0, at least one of these faults must be active
    uint forbid_fault_mask;   // none of these faults may be active
    uint min_dwell;
    GuardKind guard;
    SafetyState to;
}

struct SafetyExecutive {
    SafetyState state;
    SafetyState prev_state;
    FaultBank faults;
    uint state_ticks;
    uint total_ticks;
    uint transition_count;
    bool motors_enabled;
    uint torque_limit_pct;
    uint degraded_timer;
}

fn uint cmd_bit(MissionCmd c) {
    return 1u << (uint)c;
}

fn void exec_init(SafetyExecutive* ex) {
    ex.state = SafetyState.BOOT_BIT;
    ex.prev_state = SafetyState.BOOT_BIT;
    fault_table::bank_init(&ex.faults);
    ex.state_ticks = 0;
    ex.total_ticks = 0;
    ex.transition_count = 0;
    ex.motors_enabled = false;
    ex.torque_limit_pct = 0;
    ex.degraded_timer = 0;
}

fn uint evaluate_raw_faults(TelemetrySample* t) {
    uint f = 0;
    if (t.hw_estop_pin) f |= fault_table::BIT_ESTOP_HW;
    if (t.imu_age_ms > 25) f |= fault_table::BIT_IMU_TIMEOUT;
    if (t.gps_age_ms > 400) f |= fault_table::BIT_GPS_LOSS;
    if (t.comms_age_ms > 800) f |= fault_table::BIT_COMMS_TIMEOUT;
    if (t.batt_mv < 21200) f |= fault_table::BIT_BATT_LOW;
    if (t.batt_mv < 19800) f |= fault_table::BIT_BATT_CRIT;
    if (t.max_phase_ma > 45000) f |= fault_table::BIT_MOTOR_OVERCURRENT;
    if (t.pos_radial_mm > 120000) f |= fault_table::BIT_GEOFENCE_BREACH;
    if (t.roll_mdeg > 55000 || t.roll_mdeg < -55000 || t.pitch_mdeg > 50000 || t.pitch_mdeg < -50000) {
        f |= fault_table::BIT_ATTITUDE_LIMIT;
    }
    if (t.lidar_age_ms > 150) f |= fault_table::BIT_LIDAR_TIMEOUT;
    if (t.heartbeat_age_ms > 120) f |= fault_table::BIT_WATCHDOG_BITE;
    if (t.actuator_stalled) f |= fault_table::BIT_ACTUATOR_STALL;
    return f;
}

fn bool check_guard(SafetyExecutive* ex, TelemetrySample* t, GuardKind g) {
    switch (g) {
        case GuardKind.NONE: return true;
        case GuardKind.ALT_AIRBORNE: return t.alt_mm >= 1500;
        case GuardKind.ALT_TOUCHDOWN: return t.alt_mm <= 120;
        case GuardKind.BATT_OK: return t.batt_mv >= 21600;
        case GuardKind.DEGRADED_ESCALATE: return ex.degraded_timer >= 25;
        case GuardKind.ALL_FAULTS_CLEAR: return ex.faults.latched_flags == 0;
    }
}

const uint NUM_RULES = 17;

fn TransitionRule get_rule(uint idx) {
    const uint ANY_CMD = 0xFFFFFFFF;
    const uint ALL_CRIT = fault_table::MASK_ESTOP_LATCH | fault_table::MASK_SAFE_LAND;
    const uint ALL_FAULTS = ALL_CRIT | fault_table::MASK_DEGRADED;

    TransitionRule[NUM_RULES] rules = {
        // Priority 0: Immediate hardware / critical latch faults override every state except ESTOP_LATCHED
        { SafetyState.BOOT_BIT,          ANY_CMD, fault_table::MASK_ESTOP_LATCH, 0, 0, GuardKind.NONE, SafetyState.ESTOP_LATCHED },
        { SafetyState.IDLE_DISARMED,     ANY_CMD, fault_table::MASK_ESTOP_LATCH, 0, 0, GuardKind.NONE, SafetyState.ESTOP_LATCHED },
        { SafetyState.ARMED_GROUND,      ANY_CMD, fault_table::MASK_ESTOP_LATCH, 0, 0, GuardKind.NONE, SafetyState.ESTOP_LATCHED },
        { SafetyState.TAKEOFF,           ANY_CMD, fault_table::MASK_ESTOP_LATCH, 0, 0, GuardKind.NONE, SafetyState.ESTOP_LATCHED },
        { SafetyState.AUTONOMOUS_CRUISE, ANY_CMD, fault_table::MASK_ESTOP_LATCH, 0, 0, GuardKind.NONE, SafetyState.ESTOP_LATCHED },
        { SafetyState.DEGRADED_LOITER,   ANY_CMD, fault_table::MASK_ESTOP_LATCH, 0, 0, GuardKind.NONE, SafetyState.ESTOP_LATCHED },
        { SafetyState.SAFE_LAND,         ANY_CMD, fault_table::MASK_ESTOP_LATCH, 0, 0, GuardKind.NONE, SafetyState.ESTOP_LATCHED },

        // Priority 1: Airborne SAFE_LAND faults trigger deterministic descent
        { SafetyState.TAKEOFF,           ANY_CMD, fault_table::MASK_SAFE_LAND, 0, 0, GuardKind.NONE, SafetyState.SAFE_LAND },
        { SafetyState.AUTONOMOUS_CRUISE, ANY_CMD, fault_table::MASK_SAFE_LAND, 0, 0, GuardKind.NONE, SafetyState.SAFE_LAND },
        { SafetyState.DEGRADED_LOITER,   ANY_CMD, fault_table::MASK_SAFE_LAND, 0, 0, GuardKind.NONE, SafetyState.SAFE_LAND },

        // Priority 2: Degraded faults / timeout escalation
        { SafetyState.AUTONOMOUS_CRUISE, ANY_CMD, fault_table::MASK_DEGRADED, 0, 0, GuardKind.NONE, SafetyState.DEGRADED_LOITER },
        { SafetyState.DEGRADED_LOITER,   ANY_CMD, 0, fault_table::MASK_ESTOP_LATCH, 25, GuardKind.DEGRADED_ESCALATE, SafetyState.SAFE_LAND },
        { SafetyState.DEGRADED_LOITER,   ANY_CMD, 0, ALL_FAULTS, 5, GuardKind.ALL_FAULTS_CLEAR, SafetyState.AUTONOMOUS_CRUISE },

        // Priority 3: Nominal mission lifecycle & guarded transitions
        { SafetyState.BOOT_BIT,          cmd_bit(MissionCmd.BIT_PASS),      0, ALL_FAULTS, 3, GuardKind.BATT_OK,          SafetyState.IDLE_DISARMED },
        { SafetyState.IDLE_DISARMED,     cmd_bit(MissionCmd.ARM),           0, ALL_FAULTS, 2, GuardKind.BATT_OK,          SafetyState.ARMED_GROUND },
        { SafetyState.ARMED_GROUND,      cmd_bit(MissionCmd.START_TAKEOFF), 0, ALL_FAULTS, 2, GuardKind.NONE,             SafetyState.TAKEOFF },
        { SafetyState.TAKEOFF,           cmd_bit(MissionCmd.ENTER_CRUISE),  0, ALL_FAULTS, 3, GuardKind.ALT_AIRBORNE,     SafetyState.AUTONOMOUS_CRUISE },
    };
    return rules[idx];
}

fn SafetyState eval_secondary_transitions(SafetyExecutive* ex, TelemetrySample* t) {
    uint lf = ex.faults.latched_flags;
    switch (ex.state) {
        case SafetyState.ARMED_GROUND:
            if (t.cmd == MissionCmd.DISARM) return SafetyState.IDLE_DISARMED;
            if ((lf & fault_table::MASK_SAFE_LAND) != 0) return SafetyState.IDLE_DISARMED;
            break;
        case SafetyState.AUTONOMOUS_CRUISE:
            if (t.cmd == MissionCmd.REQUEST_LAND) return SafetyState.SAFE_LAND;
            break;
        case SafetyState.DEGRADED_LOITER:
            if (t.cmd == MissionCmd.REQUEST_LAND) return SafetyState.SAFE_LAND;
            break;
        case SafetyState.SAFE_LAND:
            if (ex.state_ticks >= 3 && t.alt_mm <= 120) return SafetyState.IDLE_DISARMED;
            break;
        case SafetyState.ESTOP_LATCHED:
            if (t.cmd == MissionCmd.RESET_LATCH && lf == 0 && ex.state_ticks >= 5) {
                return SafetyState.IDLE_DISARMED;
            }
            break;
        default:
            break;
    }
    return ex.state;
}

fn void update_outputs(SafetyExecutive* ex) {
    switch (ex.state) {
        case SafetyState.BOOT_BIT:
        case SafetyState.IDLE_DISARMED:
        case SafetyState.ESTOP_LATCHED:
            ex.motors_enabled = false;
            ex.torque_limit_pct = 0;
            break;
        case SafetyState.ARMED_GROUND:
            ex.motors_enabled = true;
            ex.torque_limit_pct = 25;
            break;
        case SafetyState.TAKEOFF:
        case SafetyState.AUTONOMOUS_CRUISE:
            ex.motors_enabled = true;
            ex.torque_limit_pct = 100;
            break;
        case SafetyState.DEGRADED_LOITER:
            ex.motors_enabled = true;
            ex.torque_limit_pct = 70;
            break;
        case SafetyState.SAFE_LAND:
            ex.motors_enabled = true;
            ex.torque_limit_pct = 60;
            break;
    }
}

fn void exec_step(SafetyExecutive* ex, TelemetrySample* t) {
    uint raw = evaluate_raw_faults(t);
    bool clear_sticky = (t.cmd == MissionCmd.RESET_LATCH) && (ex.state == SafetyState.ESTOP_LATCHED || ex.state == SafetyState.IDLE_DISARMED);
    fault_table::bank_update(&ex.faults, raw, clear_sticky);

    if (ex.state == SafetyState.DEGRADED_LOITER) {
        ex.degraded_timer++;
    } else {
        ex.degraded_timer = 0;
    }

    SafetyState next = ex.state;
    uint cbit = cmd_bit(t.cmd);
    uint lf = ex.faults.latched_flags;

    bool matched = false;
    for (uint i = 0; i < NUM_RULES; i++) {
        TransitionRule r = get_rule(i);
        if (r.from != ex.state) continue;
        if ((r.cmd_mask & cbit) == 0) continue;
        if (r.req_fault_any != 0 && (lf & r.req_fault_any) == 0) continue;
        if ((lf & r.forbid_fault_mask) != 0) continue;
        if (ex.state_ticks < r.min_dwell) continue;
        if (!check_guard(ex, t, r.guard)) continue;
        next = r.to;
        matched = true;
        break;
    }

    if (!matched) {
        next = eval_secondary_transitions(ex, t);
    }

    if (next != ex.state) {
        ex.prev_state = ex.state;
        ex.state = next;
        ex.state_ticks = 0;
        ex.transition_count++;
    } else {
        ex.state_ticks++;
    }
    ex.total_ticks++;
    update_outputs(ex);
}
