const ws = @import("world_state.zig");
const WorldState = ws.WorldState;
const Bit = ws.Bit;

pub const Action = struct {
    id: u16,
    name: []const u8,
    base_cost: u32,
    pre: WorldState,
    eff: WorldState,
};

fn act(
    id: u16,
    name: []const u8,
    cost: u32,
    comptime pre_bits: []const struct { Bit, bool },
    comptime eff_bits: []const struct { Bit, bool },
) Action {
    var pre = WorldState{};
    inline for (pre_bits) |kv| {
        pre.set(kv[0], kv[1]);
    }
    var eff = WorldState{};
    inline for (eff_bits) |kv| {
        eff.set(kv[0], kv[1]);
    }
    return .{
        .id = id,
        .name = name,
        .base_cost = cost,
        .pre = pre,
        .eff = eff,
    };
}

pub fn buildActionLibrary(out: *[40]Action) []const Action {
    var n: usize = 0;
    const push = struct {
        fn add(arr: *[40]Action, idx: *usize, a: Action) void {
            arr[idx.*] = a;
            idx.* += 1;
        }
    }.add;

    // Movement & positioning
    push(out, &n, act(0, "MoveToCourtyard", 2, &.{.{ .injured, false }}, &.{
        .{ .at_courtyard, true }, .{ .at_depot, false }, .{ .at_security_hub, false }, .{ .at_vault, false }, .{ .at_helipad, false }, .{ .in_vents, false },
    }));
    push(out, &n, act(1, "MoveToDepot", 3, &.{.{ .at_courtyard, true }}, &.{
        .{ .at_depot, true }, .{ .at_courtyard, false }, .{ .at_security_hub, false }, .{ .at_vault, false }, .{ .at_helipad, false },
    }));
    push(out, &n, act(2, "SlipIntoShadow", 2, &.{.{ .power_on, false }}, &.{.{ .in_shadow, true }}));
    push(out, &n, act(3, "TakeCover", 1, &.{}, &.{.{ .in_cover, true }}));
    push(out, &n, act(4, "PryVentGrate", 3, &.{ .{ .at_courtyard, true }, .{ .has_knife, true } }, &.{.{ .vent_grate_open, true }}));
    push(out, &n, act(5, "CrawlVentsToSecurity", 4, &.{ .{ .vent_grate_open, true }, .{ .at_courtyard, true } }, &.{
        .{ .in_vents, true }, .{ .at_security_hub, true }, .{ .at_courtyard, false }, .{ .in_shadow, true },
    }));
    push(out, &n, act(6, "EnterSecurityHubDoor", 2, &.{ .{ .at_courtyard, true }, .{ .door_locked, false } }, &.{
        .{ .at_security_hub, true }, .{ .at_courtyard, false }, .{ .in_vents, false },
    }));
    push(out, &n, act(7, "MoveToVault", 3, &.{ .{ .at_security_hub, true }, .{ .turret_online, false } }, &.{
        .{ .at_vault, true }, .{ .at_security_hub, false }, .{ .at_courtyard, false }, .{ .in_vents, false },
    }));
    push(out, &n, act(8, "MoveToHelipadStealth", 4, &.{ .{ .at_vault, true }, .{ .alarm_active, false }, .{ .guard_alert, false } }, &.{
        .{ .at_helipad, true }, .{ .at_vault, false }, .{ .exfil_cleared, true },
    }));
    push(out, &n, act(9, "SprintToHelipadLoud", 6, &.{ .{ .at_vault, true }, .{ .turret_online, false }, .{ .injured, false } }, &.{
        .{ .at_helipad, true }, .{ .at_vault, false }, .{ .stamina_low, true },
    }));

    // Scavenging & gear prep
    push(out, &n, act(10, "ScavengeDepotGear", 3, &.{.{ .at_depot, true }}, &.{
        .{ .has_pistol, true }, .{ .has_ammo_pouch, true }, .{ .has_smoke_grenade, true }, .{ .has_medkit, true },
    }));
    push(out, &n, act(11, "LootRifleCrate", 4, &.{ .{ .at_depot, true }, .{ .door_locked, false } }, &.{
        .{ .has_rifle, true }, .{ .has_emp_grenade, true },
    }));
    push(out, &n, act(12, "ReloadPistol", 2, &.{ .{ .has_pistol, true }, .{ .has_ammo_pouch, true } }, &.{.{ .pistol_loaded, true }}));
    push(out, &n, act(13, "ReloadRifle", 2, &.{ .{ .has_rifle, true }, .{ .has_ammo_pouch, true } }, &.{.{ .rifle_loaded, true }}));
    push(out, &n, act(14, "ApplyMedkit", 3, &.{ .{ .has_medkit, true }, .{ .injured, true }, .{ .in_cover, true } }, &.{
        .{ .injured, false }, .{ .has_medkit, false },
    }));
    push(out, &n, act(15, "EquipGuardDisguise", 4, &.{ .{ .guard_neutralized, true }, .{ .alarm_active, false } }, &.{
        .{ .disguise_equipped, true }, .{ .in_shadow, true },
    }));

    // Security & sabotage
    push(out, &n, act(16, "PickSecurityLock", 4, &.{ .{ .at_courtyard, true }, .{ .has_lockpick, true }, .{ .guard_alert, false } }, &.{
        .{ .door_locked, false },
    }));
    push(out, &n, act(17, "UnlockWithKeycard", 1, &.{ .{ .has_keycard, true } }, &.{
        .{ .door_locked, false }, .{ .vault_open, true },
    }));
    push(out, &n, act(18, "CutPowerGrid", 3, &.{ .{ .at_courtyard, true }, .{ .has_knife, true } }, &.{
        .{ .power_on, false }, .{ .cameras_active, false }, .{ .turret_online, false },
    }));
    push(out, &n, act(19, "LoopCameras", 3, &.{ .{ .at_security_hub, true }, .{ .has_hacking_rig, true }, .{ .power_on, true } }, &.{
        .{ .cameras_active, false },
    }));
    push(out, &n, act(20, "DisableTurretTerminal", 3, &.{ .{ .at_security_hub, true }, .{ .has_hacking_rig, true } }, &.{
        .{ .turret_online, false },
    }));
    push(out, &n, act(21, "ThrowEmpAtTurret", 3, &.{ .{ .has_emp_grenade, true }, .{ .at_security_hub, true } }, &.{
        .{ .turret_online, false }, .{ .cameras_active, false }, .{ .has_emp_grenade, false }, .{ .distraction_active, true },
    }));
    push(out, &n, act(22, "SilenceAlarm", 4, &.{ .{ .at_security_hub, true }, .{ .has_hacking_rig, true }, .{ .alarm_active, true } }, &.{
        .{ .alarm_active, false }, .{ .guard_alert, false },
    }));
    push(out, &n, act(23, "JamComms", 2, &.{.{ .has_hacking_rig, true }}, &.{
        .{ .radio_jammed, true },
    }));

    // Combat & guard handling
    push(out, &n, act(24, "ThrowDistractionSmoke", 2, &.{ .{ .has_smoke_grenade, true }, .{ .in_cover, true } }, &.{
        .{ .distraction_active, true }, .{ .has_smoke_grenade, false }, .{ .in_shadow, true },
    }));
    push(out, &n, act(25, "StealthTakedownGuard", 3, &.{ .{ .has_knife, true }, .{ .in_shadow, true }, .{ .guard_alert, false } }, &.{
        .{ .guard_neutralized, true }, .{ .has_keycard, true }, .{ .guard_patrolling, false },
    }));
    push(out, &n, act(26, "SuppressedPistolShot", 4, &.{ .{ .has_pistol, true }, .{ .pistol_loaded, true }, .{ .in_cover, true } }, &.{
        .{ .guard_neutralized, true }, .{ .has_keycard, true }, .{ .guard_patrolling, false },
    }));
    push(out, &n, act(27, "RifleSuppressGuard", 5, &.{ .{ .has_rifle, true }, .{ .rifle_loaded, true }, .{ .in_cover, true } }, &.{
        .{ .guard_neutralized, true }, .{ .commander_neutralized, true }, .{ .alarm_active, true }, .{ .guard_alert, true },
    }));
    push(out, &n, act(28, "FlankCommanderWithDisguise", 3, &.{ .{ .disguise_equipped, true }, .{ .has_knife, true }, .{ .at_vault, true } }, &.{
        .{ .commander_neutralized, true }, .{ .vault_open, true },
    }));
    push(out, &n, act(29, "CrackVaultTerminal", 4, &.{ .{ .at_vault, true }, .{ .has_hacking_rig, true }, .{ .cameras_active, false } }, &.{
        .{ .vault_open, true },
    }));
    push(out, &n, act(30, "ExtractIntel", 2, &.{ .{ .at_vault, true }, .{ .vault_open, true } }, &.{
        .{ .intel_acquired, true },
    }));
    push(out, &n, act(31, "DecryptIntelOnSite", 3, &.{ .{ .intel_acquired, true }, .{ .has_hacking_rig, true } }, &.{
        .{ .intel_encrypted, false },
    }));
    push(out, &n, act(32, "ClearHelipadAA", 4, &.{ .{ .at_helipad, true }, .{ .commander_neutralized, true }, .{ .radio_jammed, true } }, &.{
        .{ .exfil_cleared, true },
    }));
    push(out, &n, act(33, "BoardExfilChopper", 2, &.{ .{ .at_helipad, true }, .{ .exfil_cleared, true }, .{ .intel_acquired, true } }, &.{
        .{ .exfil_reached, true },
    }));
    push(out, &n, act(34, "EmergencySmokeExfil", 5, &.{ .{ .at_helipad, true }, .{ .has_smoke_grenade, true }, .{ .intel_acquired, true } }, &.{
        .{ .exfil_reached, true }, .{ .has_smoke_grenade, false },
    }));
    push(out, &n, act(35, "RestRecoverStamina", 2, &.{ .{ .in_cover, true }, .{ .guard_alert, false } }, &.{
        .{ .stamina_low, false },
    }));

    return out[0..n];
}
