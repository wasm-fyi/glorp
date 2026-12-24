// Weighted interval scheduling DP with sorted finish times and binary search.

const N = 96;

const Job = struct {
    start: u32,
    finish: u32,
    weight: u32,
};

fn sortByFinish(jobs: *[N]Job) void {
    // Insertion sort by finish time
    for (1..N) |i| {
        const key = jobs[i];
        var j = i;
        while (j > 0 and jobs[j - 1].finish > key.finish) : (j -= 1) {
            jobs[j] = jobs[j - 1];
        }
        jobs[j] = key;
    }
}

fn findPrevNonOverlap(jobs: *const [N]Job, idx: usize) usize {
    const s = jobs[idx].start;
    var lo: usize = 0;
    var hi: usize = idx;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        if (jobs[mid].finish <= s) {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    return lo; // 1-based DP index (0 means none)
}

export fn benchmark() u32 {
    var src_jobs: [N]Job = undefined;
    var jobs: [N]Job = undefined;
    var dp: [N + 1]u32 = undefined;
    var dp_copy: [N + 1]u32 = undefined;

    var seed: u32 = 0x1A7E_9901;
    var hash: u32 = 0x811C_9DC5;

    for (0..32) |_| {
        for (0..N) |i| {
            seed = seed *% 1664525 +% 1013904223;
            const st = (seed >> 16) & 511;
            seed = seed *% 1664525 +% 1013904223;
            const dur = 8 +% ((seed >> 16) & 63);
            const wt = 10 +% ((seed >> 22) & 255);
            src_jobs[i] = .{ .start = st, .finish = st +% dur, .weight = wt };
        }

        @memcpy(jobs[0..N], src_jobs[0..N]);
        sortByFinish(&jobs);

        dp[0] = 0;
        for (0..N) |i| {
            const prev = findPrevNonOverlap(&jobs, i);
            const take = dp[prev] +% jobs[i].weight;
            const skip = dp[i];
            dp[i + 1] = if (take > skip) take else skip;
        }

        @memcpy(dp_copy[0 .. N + 1], dp[0 .. N + 1]);
        hash = (hash *% 16777619) ^ dp_copy[N] ^ dp_copy[N / 2];
    }
    return hash;
}
