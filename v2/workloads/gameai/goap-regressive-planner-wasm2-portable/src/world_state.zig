const std = @import("std");

pub const Bit = enum(u6) {
    has_knife = 0,
    has_pistol = 1,
    pistol_loaded = 2,
    has_rifle = 3,
    rifle_loaded = 4,
    has_ammo_pouch = 5,
    has_keycard = 6,
    has_lockpick = 7,
    has_hacking_rig = 8,
    has_emp_grenade = 9,
    has_smoke_grenade = 10,
    has_medkit = 11,
    injured = 12,
    stamina_low = 13,
    in_cover = 14,
    in_shadow = 15,
    in_vents = 16,
    at_courtyard = 17,
    at_depot = 18,
    at_security_hub = 19,
    at_vault = 20,
    at_helipad = 21,
    power_on = 22,
    cameras_active = 23,
    alarm_active = 24,
    turret_online = 25,
    door_locked = 26,
    vault_open = 27,
    vent_grate_open = 28,
    guard_patrolling = 29,
    guard_alert = 30,
    guard_neutralized = 31,
    commander_neutralized = 32,
    intel_encrypted = 33,
    intel_acquired = 34,
    radio_jammed = 35,
    distraction_active = 36,
    exfil_cleared = 37,
    exfil_reached = 38,
    disguise_equipped = 39,
};

pub inline fn mask(b: Bit) u64 {
    return @as(u64, 1) << @intFromEnum(b);
}

pub const WorldState = struct {
    values: u64 = 0,
    care: u64 = 0,

    pub fn set(self: *WorldState, b: Bit, val: bool) void {
        const m = mask(b);
        self.care |= m;
        if (val) {
            self.values |= m;
        } else {
            self.values &= ~m;
        }
    }

    pub inline fn get(self: WorldState, b: Bit) bool {
        return (self.values & mask(b)) != 0;
    }

    pub inline fn canonical(self: WorldState) WorldState {
        return .{ .values = self.values & self.care, .care = self.care };
    }

    /// True if concrete `current` satisfies all cared-for bits in `goal`.
    pub inline fn satisfies(current: WorldState, goal: WorldState) bool {
        return ((current.values ^ goal.values) & goal.care) == 0;
    }

    /// Admissible heuristic: number of goal bits not yet satisfied by `current`.
    pub inline fn unsatisfiedBits(current: WorldState, goal: WorldState) u32 {
        return @popCount((current.values ^ goal.values) & goal.care);
    }

    /// Regress `goal` backward through an action (pre, eff).
    /// Returns null if the action is irrelevant, clobbers a required goal bit,
    /// or its preconditions contradict un-overwritten goal bits.
    pub fn regress(goal: WorldState, pre: WorldState, eff: WorldState) ?WorldState {
        const overlap = eff.care & goal.care;
        if (overlap == 0) return null;

        // Every goal bit touched by `eff` must match the goal's desired value
        if (((eff.values ^ goal.values) & overlap) != 0) return null;

        // Must actually contribute at least one cared-for bit (avoid no-op loops)
        const remaining_care = goal.care & ~eff.care;
        // Preconditions must not conflict with surviving goal requirements
        if (((pre.values ^ goal.values) & (pre.care & remaining_care)) != 0) return null;

        const next_care = remaining_care | pre.care;
        const next_values = ((goal.values & remaining_care) | (pre.values & pre.care)) & next_care;
        return WorldState{
            .values = next_values,
            .care = next_care,
        };
    }

    /// Apply forward effect of an action onto concrete world state if preconditions hold.
    pub fn applyForward(current: WorldState, pre: WorldState, eff: WorldState) ?WorldState {
        if (!satisfies(current, pre)) return null;
        return WorldState{
            .values = (current.values & ~eff.care) | (eff.values & eff.care),
            .care = current.care | eff.care,
        };
    }
};
