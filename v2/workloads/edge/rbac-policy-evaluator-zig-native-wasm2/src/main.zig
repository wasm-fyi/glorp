const ROLES: usize = 16;
const DENY_RULES: usize = 32;
const PREFIX_LEN: usize = 8;

var role_allow: [ROLES]u32 = undefined;
var role_deny: [ROLES]u32 = undefined;
var rule_prefixes: [DENY_RULES * PREFIX_LEN]u8 = undefined;
var rule_lens: [DENY_RULES]u8 = undefined;
var rule_masks: [DENY_RULES]u32 = undefined;
var path_buf: [PREFIX_LEN]u8 = undefined;
var scratch_buf: [PREFIX_LEN]u8 = undefined;

fn lcg(state: *u32) u32 {
    state.* = state.* *% 1664525 +% 1013904223;
    return state.*;
}

export fn benchmark() u32 {
    var rng: u32 = 0x51a7c0de;

    for (0..ROLES) |r| {
        role_allow[r] = lcg(&rng) | 0x0000000f;
        role_deny[r] = lcg(&rng) & 0x0f0f0f0f;
    }

    for (0..DENY_RULES) |i| {
        const plen: usize = 2 + (i % 5);
        rule_lens[i] = @intCast(plen);
        rule_masks[i] = @as(u32, 1) << @as(u5, @intCast(i & 31));
        for (0..PREFIX_LEN) |k| {
            rule_prefixes[i * PREFIX_LEN + k] = @intCast(97 + ((lcg(&rng) >> 16) % 6));
        }
    }

    var allowed_cnt: u32 = 0;
    var denied_cnt: u32 = 0;
    var digest: u32 = 0x811c9dc5;

    for (0..2048) |req| {
        const r1: usize = @intCast((lcg(&rng) >> 24) % ROLES);
        const r2: usize = @intCast((lcg(&rng) >> 24) % ROLES);
        const perm_bit: u32 = @as(u32, 1) << @as(u5, @intCast((lcg(&rng) >> 20) & 31));

        for (0..PREFIX_LEN) |k| {
            scratch_buf[k] = @intCast(97 + ((lcg(&rng) >> 16) % 6));
        }
        @memcpy(path_buf[0..PREFIX_LEN], scratch_buf[0..PREFIX_LEN]);

        const eff_allow = role_allow[r1] | role_allow[r2];
        const eff_deny = role_deny[r1] | role_deny[r2];
        var permitted = ((eff_allow & perm_bit) != 0) and ((eff_deny & perm_bit) == 0);

        if (permitted) {
            for (0..DENY_RULES) |rule| {
                if ((rule_masks[rule] & perm_bit) == 0) continue;
                const plen: usize = rule_lens[rule];
                var match = true;
                for (0..plen) |k| {
                    if (path_buf[k] != rule_prefixes[rule * PREFIX_LEN + k]) {
                        match = false;
                        break;
                    }
                }
                if (match) {
                    permitted = false;
                    break;
                }
            }
        }

        if (permitted) {
            allowed_cnt +%= 1;
            digest = (digest ^ @as(u32, @intCast(req))) *% 16777619;
        } else {
            denied_cnt +%= 1;
            digest = (digest +% perm_bit) ^ (digest >> 7);
        }
    }

    return digest ^ (allowed_cnt *% 65521) ^ (denied_cnt *% 257);
}
