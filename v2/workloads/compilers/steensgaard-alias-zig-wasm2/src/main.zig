const std = @import("std");
const steens = @import("steensgaard.zig");
const Steensgaard = steens.Steensgaard;
const Stmt = steens.Stmt;
const NONE = steens.NONE;

var arena_storage: [768 * 1024]u8 = undefined;

fn mix64(h: u64, v: u64) u64 {
    var x = h ^ v;
    x *%= 0x100000001b3;
    x ^= x >> 33;
    x *%= 0xff51afd7ed558ccd;
    x ^= x >> 33;
    return x;
}

fn verifyGoldenSuite(alloc: std.mem.Allocator, digest: *u64) !bool {
    // Test 1: Disjointness + equality-based merge + order-independent pending queue activation
    {
        var s = try Steensgaard.init(alloc, 12, 2);
        // vars: 0=p, 1=q, 2=r, 3=x, 4=y, 5=z, 6=a, 7=b, 8=c, 9=fp, 10=res, 11=arg
        // Deferred pending test: a = *p BEFORE p = &b and b = &z
        try s.processStmt(.{ .kind = .load, .a = 6, .b = 0 }); // a = *p (p is bot -> pending!)
        try s.processStmt(.{ .kind = .addr_of, .a = 0, .b = 7 }); // p = &b (drains pending)
        try s.processStmt(.{ .kind = .addr_of, .a = 7, .b = 5 }); // b = &z

        // Now a and b must BOTH point to z!
        if (!s.mayAlias(6, 7)) return false;

        // Disjoint pointers: q = &x, c = &y -> must not alias
        try s.processStmt(.{ .kind = .addr_of, .a = 1, .b = 3 });
        try s.processStmt(.{ .kind = .addr_of, .a = 8, .b = 4 });
        if (s.mayAlias(1, 8)) return false;

        // Steensgaard symmetric merge: r = q; r = c => q and c now alias!
        try s.processStmt(.{ .kind = .assign, .a = 2, .b = 1 });
        try s.processStmt(.{ .kind = .assign, .a = 2, .b = 8 });
        if (!s.mayAlias(1, 8)) return false;
        if (s.mayAlias(1, 6)) return false;

        // Function pointer lambda unification:
        // fn0: (p0, p1) -> ret: *p0 = p1; ret = p0
        const sig0 = s.lambdas.items[s.nodes.items[s.func_ecrs.items[0]].lambda];
        try s.cjoin(sig0.ret, sig0.arg0);
        // fp = &fn0; res = (*fp)(arg, x)
        try s.processStmt(.{ .kind = .func_addr, .a = 9, .b = 0 });
        try s.processStmt(.{ .kind = .addr_of, .a = 11, .b = 5 }); // arg = &z
        try s.processStmt(.{ .kind = .call_indirect, .a = 10, .b = 9, .c = 11, .d = 3 });
        // res now aliases arg (and a, b)!
        if (!s.mayAlias(10, 11)) return false;
        if (!s.mayAlias(10, 6)) return false;

        digest.* = mix64(digest.*, s.pending_count);
        digest.* = mix64(digest.*, s.join_ops);
        digest.* = mix64(digest.*, s.countDistinctClasses());
    }
    return true;
}

fn runProceduralTrial(alloc: std.mem.Allocator, seed: u64, n_vars: u32, n_stmts: u32, digest: *u64) !bool {
    var prng = std.Random.DefaultPrng.init(seed);
    const rand = prng.random();

    const n_funcs: u32 = 4;
    var s = try Steensgaard.init(alloc, n_vars, n_funcs);

    // Wire each function's lambda signature to dedicated parameter/return vars at end of var table
    // (last 3*n_funcs vars are formal params/rets)
    const body_vars = n_vars - n_funcs * 3;
    for (0..n_funcs) |fi| {
        const f: u32 = @intCast(fi);
        const base = body_vars + f * 3;
        const lid = s.nodes.items[s.func_ecrs.items[f]].lambda;
        const sig = s.lambdas.items[lid];
        try s.cjoin(sig.arg0, s.var_ecrs.items[base]);
        try s.cjoin(sig.arg1, s.var_ecrs.items[base + 1]);
        try s.cjoin(s.var_ecrs.items[base + 2], sig.ret);
    }

    var stmts = try std.ArrayListUnmanaged(Stmt).initCapacity(alloc, n_stmts);
    for (0..n_stmts) |si| {
        const r = rand.intRangeAtMost(u8, 0, 99);
        const v0 = rand.uintLessThan(u32, body_vars);
        const v1 = rand.uintLessThan(u32, body_vars);
        const v2 = rand.uintLessThan(u32, body_vars);

        const stmt: Stmt = if (si < n_vars / 4)
            .{ .kind = .addr_of, .a = v0, .b = v1 }
        else if (r < 20)
            .{ .kind = .addr_of, .a = v0, .b = v1 }
        else if (r < 48)
            .{ .kind = .assign, .a = v0, .b = v1 }
        else if (r < 64)
            .{ .kind = .load, .a = v0, .b = v1 }
        else if (r < 78)
            .{ .kind = .store, .a = v0, .b = v1 }
        else if (r < 88)
            .{ .kind = .alloc, .a = v0, .b = @intCast(si) }
        else if (r < 94)
            .{ .kind = .func_addr, .a = v0, .b = rand.uintLessThan(u32, n_funcs) }
        else
            .{ .kind = .call_indirect, .a = v0, .b = v1, .c = v2, .d = rand.uintLessThan(u32, body_vars) };

        try stmts.append(alloc, stmt);
        try s.processStmt(stmt);
    }

    // Verify Steensgaard equivalence invariants over all generated statements
    for (stmts.items) |st| {
        switch (st.kind) {
            .assign => {
                const p_dst = s.pointsToRep(st.a);
                const p_src = s.pointsToRep(st.b);
                if (p_src != NONE and p_dst != p_src) return false;
            },
            .addr_of => {
                const p_dst = s.pointsToRep(st.a);
                const loc_src = s.find(s.var_ecrs.items[st.b]);
                if (p_dst != loc_src) return false;
            },
            else => {},
        }
    }

    // Collect equivalence class distribution & sort for canonical digest via std.sort
    var class_sizes = try alloc.alloc(u32, s.nodes.items.len);
    @memset(class_sizes, 0);
    for (0..n_vars) |vi| {
        const rep = s.find(s.var_ecrs.items[vi]);
        class_sizes[rep] += 1;
    }
    std.sort.block(u32, class_sizes, {}, std.sort.desc(u32));

    var alias_pairs: u64 = 0;
    const sample_n = @min(n_vars, 48);
    for (0..sample_n) |i| {
        for ((i + 1)..sample_n) |j| {
            if (s.mayAlias(@intCast(i), @intCast(j))) {
                alias_pairs += 1;
                digest.* = mix64(digest.*, (@as(u64, i) << 16) | @as(u64, j));
            }
        }
    }

    var fnv = std.hash.Fnv1a_64.init();
    for (0..@min(class_sizes.len, 16)) |i| {
        var buf: [4]u8 = undefined;
        std.mem.writeInt(u32, &buf, class_sizes[i], .little);
        fnv.update(&buf);
    }

    digest.* = mix64(digest.*, fnv.final());
    digest.* = mix64(digest.*, alias_pairs);
    digest.* = mix64(digest.*, s.countDistinctClasses());
    digest.* = mix64(digest.*, s.pending_count);
    return true;
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_storage);
    const alloc = fba.allocator();

    var digest: u64 = 0xcbf29ce484222325;

    if (!(verifyGoldenSuite(alloc, &digest) catch return 0xDEAD0001)) {
        return 0xDEAD0002;
    }

    for (0..16) |trial| {
        fba.reset();
        const seed = 0x9e3779b97f4a7c15 +% @as(u64, trial) *% 0xbf58476d1ce4e5b9;
        const n_vars: u32 = 48 + @as(u32, @intCast(trial % 4)) * 24;
        const n_stmts: u32 = 128 + @as(u32, @intCast(trial % 5)) * 64;
        if (!(runProceduralTrial(alloc, seed, n_vars, n_stmts, &digest) catch return 0xDEAD0100 + trial)) {
            return 0xDEAD0200 + trial;
        }
    }

    return digest;
}
