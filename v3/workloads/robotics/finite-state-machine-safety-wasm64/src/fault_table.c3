module fault_table;

const uint NUM_FAULTS = 12;

enum FaultId : uint {
    ESTOP_HW,
    IMU_TIMEOUT,
    GPS_LOSS,
    COMMS_TIMEOUT,
    BATT_LOW,
    BATT_CRIT,
    MOTOR_OVERCURRENT,
    GEOFENCE_BREACH,
    ATTITUDE_LIMIT,
    LIDAR_TIMEOUT,
    WATCHDOG_BITE,
    ACTUATOR_STALL,
}

enum FaultSeverity : uint {
    DEGRADED,
    SAFE_LAND,
    ESTOP_LATCH,
}

const uint BIT_ESTOP_HW          = 1u << 0;
const uint BIT_IMU_TIMEOUT       = 1u << 1;
const uint BIT_GPS_LOSS          = 1u << 2;
const uint BIT_COMMS_TIMEOUT     = 1u << 3;
const uint BIT_BATT_LOW          = 1u << 4;
const uint BIT_BATT_CRIT         = 1u << 5;
const uint BIT_MOTOR_OVERCURRENT = 1u << 6;
const uint BIT_GEOFENCE_BREACH   = 1u << 7;
const uint BIT_ATTITUDE_LIMIT    = 1u << 8;
const uint BIT_LIDAR_TIMEOUT     = 1u << 9;
const uint BIT_WATCHDOG_BITE     = 1u << 10;
const uint BIT_ACTUATOR_STALL    = 1u << 11;

const uint MASK_DEGRADED = BIT_GPS_LOSS | BIT_COMMS_TIMEOUT | BIT_BATT_LOW | BIT_LIDAR_TIMEOUT;
const uint MASK_SAFE_LAND = BIT_IMU_TIMEOUT | BIT_BATT_CRIT | BIT_GEOFENCE_BREACH | BIT_WATCHDOG_BITE;
const uint MASK_ESTOP_LATCH = BIT_ESTOP_HW | BIT_MOTOR_OVERCURRENT | BIT_ATTITUDE_LIMIT | BIT_ACTUATOR_STALL;

struct FaultRule {
    uint bit;
    FaultSeverity severity;
    ushort assert_debounce;
    ushort clear_debounce;
    bool sticky_latch;
}

struct FaultBank {
    ushort[NUM_FAULTS] assert_cnt;
    ushort[NUM_FAULTS] clear_cnt;
    uint raw_flags;
    uint latched_flags;
    uint latch_history;
}

fn FaultRule get_fault_rule(uint idx) {
    FaultRule[NUM_FAULTS] table = {
        { BIT_ESTOP_HW,          FaultSeverity.ESTOP_LATCH, 1,  20, true  },
        { BIT_IMU_TIMEOUT,       FaultSeverity.SAFE_LAND,   2,  15, true  },
        { BIT_GPS_LOSS,          FaultSeverity.DEGRADED,    4,  10, false },
        { BIT_COMMS_TIMEOUT,     FaultSeverity.DEGRADED,    5,  12, false },
        { BIT_BATT_LOW,          FaultSeverity.DEGRADED,    6,  20, false },
        { BIT_BATT_CRIT,         FaultSeverity.SAFE_LAND,   4,  30, true  },
        { BIT_MOTOR_OVERCURRENT, FaultSeverity.ESTOP_LATCH, 2,  25, true  },
        { BIT_GEOFENCE_BREACH,   FaultSeverity.SAFE_LAND,   2,  20, true  },
        { BIT_ATTITUDE_LIMIT,    FaultSeverity.ESTOP_LATCH, 2,  20, true  },
        { BIT_LIDAR_TIMEOUT,     FaultSeverity.DEGRADED,    3,  10, false },
        { BIT_WATCHDOG_BITE,     FaultSeverity.SAFE_LAND,   1,  20, true  },
        { BIT_ACTUATOR_STALL,    FaultSeverity.ESTOP_LATCH, 3,  25, true  },
    };
    return table[idx];
}

fn void bank_init(FaultBank* fb) {
    for (uint i = 0; i < NUM_FAULTS; i++) {
        fb.assert_cnt[i] = 0;
        fb.clear_cnt[i] = 0;
    }
    fb.raw_flags = 0;
    fb.latched_flags = 0;
    fb.latch_history = 0;
}

fn void bank_update(FaultBank* fb, uint raw_flags, bool clear_sticky_cmd) {
    fb.raw_flags = raw_flags;
    for (uint i = 0; i < NUM_FAULTS; i++) {
        FaultRule r = get_fault_rule(i);
        bool raw_active = (raw_flags & r.bit) != 0;
        bool cur_active = (fb.latched_flags & r.bit) != 0;

        if (raw_active) {
            fb.clear_cnt[i] = 0;
            if (fb.assert_cnt[i] < 0xFFFF) fb.assert_cnt[i]++;
            if (!cur_active && fb.assert_cnt[i] >= r.assert_debounce) {
                fb.latched_flags |= r.bit;
                fb.latch_history |= r.bit;
            }
        } else {
            fb.assert_cnt[i] = 0;
            if (cur_active) {
                if (fb.clear_cnt[i] < 0xFFFF) fb.clear_cnt[i]++;
                bool can_clear = fb.clear_cnt[i] >= r.clear_debounce;
                if (r.sticky_latch && !clear_sticky_cmd) {
                    can_clear = false;
                }
                if (can_clear) {
                    fb.latched_flags &= ~r.bit;
                }
            }
        }
    }
}
