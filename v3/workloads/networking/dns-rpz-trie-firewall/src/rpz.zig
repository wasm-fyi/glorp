const std = @import("std");

pub const Trigger = enum(u8) {
    none = 0,
    client_ip = 1,
    qname = 2,
    nsdname = 3,
    nsip = 4,
    response_ip = 5,
};

pub const Action = enum(u8) {
    none = 0,
    nxdomain = 1,
    nodata = 2,
    passthru = 3,
    drop = 4,
    tcp_only = 5,
    local_cname = 6,
    local_a = 7,
};

pub const Decision = struct {
    trigger: Trigger,
    action: Action,
    rule_id: u32,
    cname_id: u32,
};

/// Normalizes an ASCII domain label to lowercase and computes dual 32-bit hashes
/// (low 32 bits for edge key, high 32 bits for slot tag verification).
pub inline fn hashLabel(label: []const u8) struct { h32: u32, tag32: u32 } {
    var h: u64 = 0xcbf29ce484222325;
    for (label) |ch| {
        const lc: u8 = if (ch >= 'A' and ch <= 'Z') ch + 32 else ch;
        h ^= lc;
        h *%= 0x100000001b3;
    }
    h ^= h >> 33;
    h *%= 0xff51afd7ed558ccd;
    h ^= h >> 33;
    return .{
        .h32 = @truncate(h),
        .tag32 = @truncate(h >> 32),
    };
}

/// Case-insensitive label equality for exact collision-free trie confirmation.
pub inline fn labelEqlLower(stored_lower: []const u8, query_raw: []const u8) bool {
    if (stored_lower.len != query_raw.len) return false;
    for (stored_lower, query_raw) |a, b| {
        const lb: u8 = if (b >= 'A' and b <= 'Z') b + 32 else b;
        if (a != lb) return false;
    }
    return true;
}

/// Evaluates RPZ precedence between an existing best decision and a candidate decision.
/// RFC 9499 / BIND RPZ precedence order: CLIENT_IP > QNAME > NSDNAME > NSIP > RESPONSE_IP.
pub fn pickHigherPrecedence(cur: Decision, cand: Decision) Decision {
    if (cand.action == .none) return cur;
    if (cur.action == .none) return cand;
    if (@intFromEnum(cand.trigger) < @intFromEnum(cur.trigger)) return cand;
    if (@intFromEnum(cand.trigger) == @intFromEnum(cur.trigger)) {
        // PASSTHRU overrides blocking rules at same trigger precedence
        if (cand.action == .passthru and cur.action != .passthru) return cand;
    }
    return cur;
}
