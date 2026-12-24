const NPATHS: usize = 64;
const PATH_LEN: usize = 32;

var paths_src: [NPATHS * PATH_LEN]u8 = undefined;
var paths: [NPATHS * PATH_LEN]u8 = undefined;

fn globMatch(pat: []const u8, text: [*]const u8, tlen: usize) bool {
    var pi: usize = 0;
    var ti: usize = 0;
    var star_pi: usize = 0xffff;
    var star_ti: usize = 0;

    while (ti < tlen) {
        if (pi < pat.len and (pat[pi] == '?' or pat[pi] == text[ti])) {
            pi += 1;
            ti += 1;
        } else if (pi < pat.len and pat[pi] == '*') {
            star_pi = pi;
            star_ti = ti;
            pi += 1;
        } else if (star_pi != 0xffff) {
            pi = star_pi + 1;
            star_ti += 1;
            ti = star_ti;
        } else {
            return false;
        }
    }
    while (pi < pat.len and pat[pi] == '*') : (pi += 1) {}
    return pi == pat.len;
}

export fn benchmark() u32 {
    var seed: u32 = 0x676c6f62;
    var p: usize = 0;
    while (p < NPATHS) : (p += 1) {
        const base = p * PATH_LEN;
        const dirs = [4]u8{ 'a', 'b', 'c', 'd' };
        paths_src[base + 0] = 's';
        paths_src[base + 1] = 'r';
        paths_src[base + 2] = 'c';
        paths_src[base + 3] = '/';
        paths_src[base + 4] = dirs[p & 3];
        paths_src[base + 5] = '/';
        var k: usize = 6;
        while (k < 24) : (k += 1) {
            seed = seed *% 1664525 +% 1013904223;
            paths_src[base + k] = @truncate('a' + ((seed >> 24) & 7));
        }
        paths_src[base + 24] = '.';
        paths_src[base + 25] = if ((p & 1) == 0) 'z' else 't';
        paths_src[base + 26] = if ((p & 1) == 0) 'i' else 's';
        paths_src[base + 27] = if ((p & 1) == 0) 'g' else 'x';
        paths_src[base + 28] = 0;
    }

    @memcpy(&paths, &paths_src);

    const patterns = [4][]const u8{
        "src/?/*.zig",
        "src/a/*a*.*",
        "src/*/*b?c*",
        "*/*.tsx",
    };

    var acc: u32 = 2166136261;
    var matches: u32 = 0;
    var pi: usize = 0;
    while (pi < 4) : (pi += 1) {
        p = 0;
        while (p < NPATHS) : (p += 1) {
            const ok = globMatch(patterns[pi], @ptrCast(&paths[p * PATH_LEN]), 28);
            if (ok) {
                matches +%= 1;
                acc = (acc ^ @as(u32, @intCast(p *% 17 +% pi))) *% 16777619;
            }
        }
    }
    return acc ^ (matches << 12);
}
