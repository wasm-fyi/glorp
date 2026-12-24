const ACCOUNTS: usize = 64;
const BATCH_ENTRIES: usize = 128;

var balances: [ACCOUNTS]i64 = undefined;
var snapshot: [ACCOUNTS]i64 = undefined;
var debit_acct: [BATCH_ENTRIES]u8 = undefined;
var credit_acct: [BATCH_ENTRIES]u8 = undefined;
var amounts: [BATCH_ENTRIES]i32 = undefined;

fn lcg(s: *u32) u32 {
    s.* = s.* *% 1664525 +% 1013904223;
    return s.*;
}

export fn benchmark() u32 {
    for (0..ACCOUNTS) |i| balances[i] = 0;

    var rng: u32 = 0xabcdef01;
    var trial_checks: u32 = 0;
    var hash: u32 = 0x811c9dc5;

    // Post 24 journal batches and verify zero-sum trial balance after each batch.
    for (0..24) |batch| {
        for (0..BATCH_ENTRIES) |e| {
            const d: u8 = @intCast((lcg(&rng) >> 16) % ACCOUNTS);
            var c: u8 = @intCast((lcg(&rng) >> 16) % ACCOUNTS);
            if (c == d) c = @intCast((@as(usize, d) + 1) % ACCOUNTS);
            const amt: i32 = @intCast(10 + ((lcg(&rng) >> 12) % 50000));
            debit_acct[e] = d;
            credit_acct[e] = c;
            amounts[e] = amt;
        }

        // Apply journal entries to account ledgers.
        for (0..BATCH_ENTRIES) |e| {
            const amt: i64 = amounts[e];
            balances[debit_acct[e]] += amt;
            balances[credit_acct[e]] -= amt;
        }

        // Snapshot ledger and verify zero-sum trial balance.
        @memcpy(snapshot[0..ACCOUNTS], balances[0..ACCOUNTS]);
        var debit_sum: i64 = 0;
        var credit_sum: i64 = 0;
        for (0..ACCOUNTS) |a| {
            const v = snapshot[a];
            if (v >= 0) debit_sum += v else credit_sum -= v;
            hash = (hash *% 16777619) ^ @as(u32, @truncate(@as(u64, @bitCast(v))));
        }

        if (debit_sum == credit_sum) {
            trial_checks +%= 1;
        }
        hash ^= @as(u32, @intCast(batch)) *% 2654435761;
    }

    return hash ^ (trial_checks *% 65521);
}
