const JSON_CAP: usize = 2048;

var json_src: [JSON_CAP]u8 = undefined;
var json_buf: [JSON_CAP]u8 = undefined;

fn putStr(dst: [*]u8, pos: usize, s: []const u8) usize {
    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        dst[pos + i] = s[i];
    }
    return pos + s.len;
}

export fn benchmark() u32 {
    var pos: usize = 0;
    pos = putStr(&json_src, pos, "{\"items\":[");
    var n: u32 = 0;
    while (n < 60 and pos + 32 < JSON_CAP) : (n += 1) {
        if (n > 0) {
            json_src[pos] = ',';
            pos += 1;
        }
        pos = putStr(&json_src, pos, "{\"v\":");
        if ((n & 3) == 1) {
            json_src[pos] = '-';
            pos += 1;
        }
        json_src[pos] = @truncate('1' + (n % 9));
        json_src[pos + 1] = @truncate('0' + ((n *% 7) % 10));
        json_src[pos + 2] = @truncate('0' + ((n *% 3) % 10));
        pos += 3;
        pos = putStr(&json_src, pos, ",\"a\":[");
        json_src[pos] = @truncate('0' + ((n +% 2) % 10));
        json_src[pos + 1] = ',';
        json_src[pos + 2] = '-';
        json_src[pos + 3] = @truncate('1' + (n % 8));
        pos += 4;
        pos = putStr(&json_src, pos, "]}");
    }
    pos = putStr(&json_src, pos, "]}");
    const total_len = pos;

    @memcpy(&json_buf, &json_src);

    var acc: u32 = 2166136261;
    var depth: i32 = 0;
    var max_depth: i32 = 0;
    var num_cnt: u32 = 0;
    var in_str = false;

    var i: usize = 0;
    while (i < total_len) {
        const ch = json_buf[i];
        if (in_str) {
            if (ch == '"') in_str = false;
            i += 1;
            continue;
        }
        if (ch == '"') {
            in_str = true;
            i += 1;
        } else if (ch == '{' or ch == '[') {
            depth +%= 1;
            if (depth > max_depth) max_depth = depth;
            acc = (acc ^ @as(u32, ch) ^ @as(u32, @bitCast(depth))) *% 16777619;
            i += 1;
        } else if (ch == '}' or ch == ']') {
            depth -%= 1;
            acc = (acc ^ @as(u32, ch)) *% 16777619;
            i += 1;
        } else if (ch == '-' or (ch >= '0' and ch <= '9')) {
            var neg = false;
            if (ch == '-') {
                neg = true;
                i += 1;
            }
            var val: i32 = 0;
            while (i < total_len and json_buf[i] >= '0' and json_buf[i] <= '9') : (i += 1) {
                val = val *% 10 +% @as(i32, json_buf[i] - '0');
            }
            if (neg) val = -%val;
            num_cnt +%= 1;
            acc = (acc ^ @as(u32, @bitCast(val))) *% 16777619;
        } else {
            i += 1;
        }
    }
    return acc ^ num_cnt ^ (@as(u32, @bitCast(max_depth)) << 16);
}
