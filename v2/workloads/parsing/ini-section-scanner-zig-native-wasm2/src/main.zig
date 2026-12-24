const INI_CAP: usize = 2048;

var ini_src: [INI_CAP]u8 = undefined;
var ini_buf: [INI_CAP]u8 = undefined;

fn emit(dst: [*]u8, pos: usize, s: []const u8) usize {
    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        dst[pos + i] = s[i];
    }
    return pos + s.len;
}

export fn benchmark() u32 {
    var pos: usize = 0;
    var sec: u32 = 0;
    while (sec < 24 and pos + 80 < INI_CAP) : (sec += 1) {
        pos = emit(&ini_src, pos, "; comment line\n[sec");
        ini_src[pos] = @truncate('a' + (sec % 26));
        pos += 1;
        pos = emit(&ini_src, pos, "]\n  key_a = ");
        ini_src[pos] = @truncate('0' + (sec % 10));
        ini_src[pos + 1] = @truncate('0' + ((sec *% 3) % 10));
        pos += 2;
        pos = emit(&ini_src, pos, " # inline\nkey_b=");
        ini_src[pos] = @truncate('a' + ((sec *% 5) % 26));
        ini_src[pos + 1] = '\n';
        pos += 2;
    }
    const total_len = pos;

    @memcpy(&ini_buf, &ini_src);

    var acc: u32 = 2166136261;
    var cur_sec_hash: u32 = 0;
    var kv_count: u32 = 0;

    var i: usize = 0;
    while (i < total_len) {
        // Find line end
        const line_start = i;
        while (i < total_len and ini_buf[i] != '\n') : (i += 1) {}
        const line_end = i;
        if (i < total_len) i += 1;

        // Trim leading spaces
        var s = line_start;
        while (s < line_end and (ini_buf[s] == ' ' or ini_buf[s] == '\t')) : (s += 1) {}
        if (s >= line_end or ini_buf[s] == ';' or ini_buf[s] == '#') continue;

        if (ini_buf[s] == '[') {
            s += 1;
            var h: u32 = 5381;
            while (s < line_end and ini_buf[s] != ']') : (s += 1) {
                h = (h *% 33) ^ @as(u32, ini_buf[s]);
            }
            cur_sec_hash = h;
            acc = (acc ^ cur_sec_hash) *% 16777619;
        } else {
            var kh: u32 = 2166136261;
            var eq: usize = s;
            while (eq < line_end and ini_buf[eq] != '=') : (eq += 1) {
                if (ini_buf[eq] != ' ') {
                    kh = (kh ^ @as(u32, ini_buf[eq])) *% 16777619;
                }
            }
            if (eq < line_end) {
                var v = eq + 1;
                var vh: u32 = 2166136261;
                while (v < line_end and ini_buf[v] != '#' and ini_buf[v] != ';') : (v += 1) {
                    if (ini_buf[v] != ' ') {
                        vh = (vh ^ @as(u32, ini_buf[v])) *% 16777619;
                    }
                }
                kv_count +%= 1;
                acc = (acc ^ cur_sec_hash ^ kh ^ vh) *% 16777619;
            }
        }
    }
    return acc ^ (kv_count << 8);
}
