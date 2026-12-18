pub fn buildLps(pattern: []const u8, lps: []u32) void {
    if (pattern.len == 0) return;
    lps[0] = 0;
    var len: u32 = 0;
    var i: usize = 1;
    while (i < pattern.len) {
        if (pattern[i] == pattern[len]) {
            len += 1;
            lps[i] = len;
            i += 1;
        } else if (len != 0) {
            len = lps[len - 1];
        } else {
            lps[i] = 0;
            i += 1;
        }
    }
}

pub fn searchAll(
    haystack: []const u8,
    pattern: []const u8,
    lps: []const u32,
    matches: []u32,
    comparisons: *u64,
) usize {
    const m = pattern.len;
    const n = haystack.len;
    if (m == 0 or n < m) return 0;

    var count: usize = 0;
    var i: usize = 0;
    var j: usize = 0;

    while (i < n) {
        comparisons.* += 1;
        if (haystack[i] == pattern[j]) {
            i += 1;
            j += 1;
            if (j == m) {
                if (count < matches.len) {
                    matches[count] = @intCast(i - m);
                }
                count += 1;
                j = lps[j - 1];
            }
        } else if (j != 0) {
            j = lps[j - 1];
        } else {
            i += 1;
        }
    }
    return count;
}
