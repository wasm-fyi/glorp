const std = @import("std");
const borsh = @import("borsh.zig");
const schema = @import("schema.zig");

var g_heap_buf: [512 * 1024]u8 = undefined;
var g_wire_a: [64 * 1024]u8 = undefined;
var g_wire_b: [64 * 1024]u8 = undefined;

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn fnv1a64Bytes(h_in: u64, data: []const u8) u64 {
    var h = h_in;
    for (data) |b| {
        h ^= b;
        h *%= 1099511628211;
    }
    return h;
}

fn fillDeterministicBytes(rng: *u64, out: []u8) void {
    var i: usize = 0;
    while (i < out.len) {
        const v = splitmix64(rng);
        const rem = @min(8, out.len - i);
        for (0..rem) |k| {
            out[i + k] = @truncate(v >> @intCast(k * 8));
        }
        i += rem;
    }
}

fn verifyKnownVectors(alloc: std.mem.Allocator) bool {
    var buf: [256]u8 = undefined;

    // 1. Canonical little-endian primitive & Option<u32> vector
    var enc = borsh.Encoder.init(&buf);
    enc.writeOptionHeader(false) catch return false;
    enc.writeOptionHeader(true) catch return false;
    enc.writeInt(u32, 0x12345678) catch return false;
    enc.writeString("borsh") catch return false;
    const expected = [_]u8{
        0x00,
        0x01, 0x78, 0x56, 0x34, 0x12,
        0x05, 0x00, 0x00, 0x00, 'b', 'o', 'r', 's', 'h',
    };
    if (!std.mem.eql(u8, enc.written(), &expected)) return false;

    // 2. HashMap canonical ordering invariance regardless of insertion order
    const entries_a = [_]borsh.MapEntry([]const u8, i64){
        .{ .key = "zeta", .val = -10 },
        .{ .key = "alpha", .val = 42 },
        .{ .key = "mu", .val = 7 },
    };
    const entries_b = [_]borsh.MapEntry([]const u8, i64){
        .{ .key = "mu", .val = 7 },
        .{ .key = "zeta", .val = -10 },
        .{ .key = "alpha", .val = 42 },
    };
    const encStr = struct {
        fn k(e: *borsh.Encoder, s: []const u8) borsh.BorshError!void {
            try e.writeString(s);
        }
        fn v(e: *borsh.Encoder, n: i64) borsh.BorshError!void {
            try e.writeInt(i64, n);
        }
    };

    var buf_a: [256]u8 = undefined;
    var buf_b: [256]u8 = undefined;
    var ea = borsh.Encoder.init(&buf_a);
    var eb = borsh.Encoder.init(&buf_b);
    ea.writeHashMap([]const u8, i64, &entries_a, alloc, encStr.k, encStr.v) catch return false;
    eb.writeHashMap([]const u8, i64, &entries_b, alloc, encStr.k, encStr.v) catch return false;
    if (!std.mem.eql(u8, ea.written(), eb.written())) return false;

    // 3. Duplicate key rejection & NaN rejection & invalid Option tag rejection
    const dup_entries = [_]borsh.MapEntry([]const u8, i64){
        .{ .key = "dup", .val = 1 },
        .{ .key = "dup", .val = 2 },
    };
    var edup = borsh.Encoder.init(&buf);
    if (edup.writeHashMap([]const u8, i64, &dup_entries, alloc, encStr.k, encStr.v)) |_| {
        return false;
    } else |err| {
        if (err != borsh.BorshError.DuplicateMapKey) return false;
    }

    var enan = borsh.Encoder.init(&buf);
    if (enan.writeF64(std.math.nan(f64))) |_| {
        return false;
    } else |err| {
        if (err != borsh.BorshError.NonCanonicalFloatNaN) return false;
    }

    const bad_opt = [_]u8{0x02};
    var dec = borsh.Decoder.init(&bad_opt);
    if (dec.readOptionHeader()) |_| {
        return false;
    } else |err| {
        if (err != borsh.BorshError.InvalidOptionTag) return false;
    }

    return true;
}

fn buildSynthesizedTx(
    round: usize,
    rng: *u64,
    alloc: std.mem.Allocator,
    reverse_maps: bool,
) !schema.SignedTransaction {
    var payer: [32]u8 = undefined;
    fillDeterministicBytes(rng, &payer);

    var sponsor: ?[32]u8 = null;
    if ((round & 1) == 0) {
        var sp: [32]u8 = undefined;
        fillDeterministicBytes(rng, &sp);
        sponsor = sp;
    }

    const memos = [_][]const u8{
        "genesis-validator-bond",
        "epoch-reward-settlement",
        "cross-shard-escrow",
        "governance-quorum-tally",
    };
    const memo: ?[]const u8 = if ((round % 3) != 0) memos[round % memos.len] else null;

    const n_accounts = 3 + (round % 5);
    const accounts = try alloc.alloc(schema.AccountMeta, n_accounts);
    for (accounts, 0..) |*acc, idx| {
        fillDeterministicBytes(rng, &acc.pubkey);
        acc.is_signer = (idx == 0) or ((splitmix64(rng) & 1) == 1);
        acc.is_writable = (splitmix64(rng) & 1) == 1;
    }

    const action: schema.ActionPayload = switch (round & 3) {
        0 => .{ .Transfer = .{
            .amount = 1_000_000 +% (splitmix64(rng) & 0xFFFF_FFFF),
            .memo_tag = @truncate(splitmix64(rng)),
        } },
        1 => blk: {
            var val_pk: [32]u8 = undefined;
            fillDeterministicBytes(rng, &val_pk);
            break :blk .{ .StakeDelegate = .{
                .validator = val_pk,
                .lamports = 500_000 +% (splitmix64(rng) & 0xFFFF_FFFF),
                .lockup_epochs = @truncate(10 + round),
            } };
        },
        2 => .{ .GovernanceVote = .{
            .proposal_id = 1000 + round,
            .approve = (round & 4) == 0,
            .weight_bps = @truncate((splitmix64(rng) % 10000) + 1),
        } },
        else => blk: {
            const cd_len = 24 + (round % 40);
            const cd = try alloc.alloc(u8, cd_len);
            fillDeterministicBytes(rng, cd);
            break :blk .{ .ContractInvoke = .{
                .method_id = @truncate(splitmix64(rng)),
                .gas_limit = 250_000 +% (round * 1000),
                .calldata = cd,
            } };
        },
    };

    const keys = [_][]const u8{
        "region", "shard", "signer_algo", "epoch", "client", "priority", "network", "protocol",
    };
    const n_attr = 4 + (round % 4);
    const attrs = try alloc.alloc(schema.MetadataEntry, n_attr);
    for (0..n_attr) |i| {
        const idx = if (reverse_maps) (n_attr - 1 - i) else i;
        attrs[i] = .{
            .key = keys[(idx + round) % keys.len],
            .val = @as(i64, @intCast(idx * 131)) - 250,
        };
    }

    const n_bal = 4 + (round % 5);
    const bals = try alloc.alloc(schema.BalanceEntry, n_bal);
    for (0..n_bal) |i| {
        const idx = if (reverse_maps) (n_bal - 1 - i) else i;
        bals[i] = .{
            .key = @intCast(1000 + idx * 17 + (round * 3)),
            .val = (@as(u128, 1) << 68) +% @as(u128, idx * 99991 + round),
        };
    }

    var sig: [64]u8 = undefined;
    fillDeterministicBytes(rng, &sig);

    return .{
        .version = 1,
        .chain_id = @as(u64, 0x534F4C_0001) +% @as(u64, round),
        .nonce = 42 + round * 7,
        .fee_rate = @as(f64, @floatFromInt(100 + round * 3)) / 64.0,
        .payer = payer,
        .sponsor = sponsor,
        .memo = memo,
        .accounts = accounts,
        .action = action,
        .attributes = attrs,
        .balances = bals,
        .signature = sig,
    };
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_heap_buf);
    const alloc = fba.allocator();

    if (!verifyKnownVectors(alloc)) return 0xDEAD0001;

    var checksum: u64 = 14695981039346656037;

    for (0..36) |round| {
        fba.reset();
        const seed_base: u64 = 0x424F525348_2026 +% (@as(u64, round) *% 0x9e3779b97f4a7c15);

        var rng_fwd = seed_base;
        const tx_fwd = buildSynthesizedTx(round, &rng_fwd, alloc, false) catch return 0xDEAD0002;
        var enc_fwd = borsh.Encoder.init(&g_wire_a);
        tx_fwd.encode(&enc_fwd, alloc) catch return 0xDEAD0003;
        const wire_fwd = enc_fwd.written();

        // Build identical transaction with reversed map insertion order and verify byte identity
        var rng_rev = seed_base;
        const tx_rev = buildSynthesizedTx(round, &rng_rev, alloc, true) catch return 0xDEAD0004;
        var enc_rev = borsh.Encoder.init(&g_wire_b);
        tx_rev.encode(&enc_rev, alloc) catch return 0xDEAD0005;
        const wire_rev = enc_rev.written();

        if (!std.mem.eql(u8, wire_fwd, wire_rev)) return 0xDEAD0006;

        // Decode and re-encode round-trip verification
        var dec = borsh.Decoder.init(wire_fwd);
        const decoded = schema.SignedTransaction.decode(&dec, alloc) catch return 0xDEAD0007;
        var enc_rt = borsh.Encoder.init(&g_wire_b);
        decoded.encode(&enc_rt, alloc) catch return 0xDEAD0008;
        if (!std.mem.eql(u8, wire_fwd, enc_rt.written())) return 0xDEAD0009;

        // Canonical SHA-256 signing digest over deterministic Borsh bytes
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(wire_fwd, &digest, .{});

        checksum = fnv1a64Bytes(checksum, wire_fwd);
        checksum = fnv1a64Bytes(checksum, &digest);
    }

    return checksum;
}
