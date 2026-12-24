const CSV_CAP: usize = 2048;

var csv_src: [CSV_CAP]u8 = undefined;
var csv_buf: [CSV_CAP]u8 = undefined;

fn appendStr(dst: [*]u8, pos: usize, s: []const u8) usize {
    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        dst[pos + i] = s[i];
    }
    return pos + s.len;
}

export fn benchmark() u32 {
    var pos: usize = 0;
    var row: u32 = 0;
    while (row < 48 and pos + 44 < CSV_CAP) : (row += 1) {
        pos = appendStr(&csv_src, pos, "\"id,");
        csv_src[pos] = @truncate('0' + (row % 10));
        pos += 1;
        pos = appendStr(&csv_src, pos, "\"\"q\"\",");
        csv_src[pos] = @truncate('0' + ((row / 10) % 10));
        pos += 1;
        pos = appendStr(&csv_src, pos, "\",");
        // Numeric field 1
        csv_src[pos] = @truncate('1' + (row % 9));
        csv_src[pos + 1] = @truncate('0' + ((row *% 3) % 10));
        csv_src[pos + 2] = ',';
        // Numeric field 2
        csv_src[pos + 3] = @truncate('0' + ((row *% 7) % 10));
        csv_src[pos + 4] = @truncate('0' + ((row *% 5) % 10));
        csv_src[pos + 5] = '\n';
        pos += 6;
    }
    const total_len = pos;

    @memcpy(&csv_buf, &csv_src);

    var acc: u32 = 2166136261;
    var in_quotes = false;
    var field_count: u32 = 0;
    var cell_num: u32 = 0;
    var cell_is_num = true;
    var cell_len: u32 = 0;

    var i: usize = 0;
    while (i < total_len) : (i += 1) {
        const ch = csv_buf[i];
        if (in_quotes) {
            if (ch == '"') {
                if (i + 1 < total_len and csv_buf[i + 1] == '"') {
                    acc = (acc ^ '"') *% 16777619;
                    i += 1;
                } else {
                    in_quotes = false;
                }
            } else {
                acc = (acc ^ @as(u32, ch)) *% 16777619;
            }
            cell_is_num = false;
            cell_len +%= 1;
        } else {
            if (ch == '"') {
                in_quotes = true;
                cell_is_num = false;
            } else if (ch == ',' or ch == '\n') {
                field_count +%= 1;
                if (cell_is_num and cell_len > 0) {
                    acc = (acc ^ cell_num) *% 16777619;
                }
                cell_num = 0;
                cell_is_num = true;
                cell_len = 0;
            } else {
                if (ch >= '0' and ch <= '9') {
                    cell_num = cell_num *% 10 +% @as(u32, ch - '0');
                } else {
                    cell_is_num = false;
                }
                cell_len +%= 1;
            }
        }
    }
    return acc ^ (field_count *% 2654435761);
}
