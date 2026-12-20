pub fn buildBadChar(pattern: []const u8) [256]usize {
    var table: [256]usize = undefined;
    const m = pattern.len;
    for (&table) |*entry| {
        entry.* = m;
    }
    if (m > 1) {
        for (pattern[0 .. m - 1], 0..) |ch, i| {
            table[ch] = m - 1 - i;
        }
    }
    return table;
}

pub fn searchAll(
    haystack: []const u8,
    pattern: []const u8,
    bad_char: *const [256]usize,
    matches: []u32,
    comparisons: *u64,
) usize {
    const m = pattern.len;
    const n = haystack.len;
    if (m == 0 or n < m) return 0;

    var count: usize = 0;
    var pos: usize = 0;

    while (pos <= n - m) {
        var j: usize = m;
        var matched = true;
        while (j > 0) {
            j -= 1;
            comparisons.* += 1;
            if (haystack[pos + j] != pattern[j]) {
                matched = false;
                break;
            }
        }
        if (matched) {
            if (count < matches.len) {
                matches[count] = @intCast(pos);
            }
            count += 1;
            pos += 1; // preserve overlapping occurrences identically to KMP
        } else {
            pos += bad_char[haystack[pos + m - 1]];
        }
    }
    return count;
}
