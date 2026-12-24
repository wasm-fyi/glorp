const PKT_SIZE: usize = 256;

var pkt_raw: [PKT_SIZE]u8 = undefined;
var pkt: [PKT_SIZE]u8 = undefined;
var name_out: [128]u8 = undefined;

fn writeLabel(buf: [*]u8, pos: usize, text: []const u8) usize {
    buf[pos] = @truncate(text.len);
    var i: usize = 0;
    while (i < text.len) : (i += 1) {
        buf[pos + 1 + i] = text[i];
    }
    return pos + 1 + text.len;
}

export fn benchmark() u32 {
    var i: usize = 0;
    while (i < PKT_SIZE) : (i += 1) {
        pkt_raw[i] = 0;
    }

    // Build wire-format DNS names with RFC 1035 compression pointers
    // Offset 12: "www.example.org."
    var p: usize = 12;
    p = writeLabel(&pkt_raw, p, "www");
    const off_example = p;
    p = writeLabel(&pkt_raw, p, "example");
    const off_org = p;
    p = writeLabel(&pkt_raw, p, "org");
    pkt_raw[p] = 0;
    p += 1;

    // Offset q1: "api" + ptr(off_example)
    const q1 = p;
    p = writeLabel(&pkt_raw, p, "api");
    pkt_raw[p] = 0xc0;
    pkt_raw[p + 1] = @truncate(off_example);
    p += 2;

    // Offset q2: "edge.cdn" + ptr(off_example)
    const q2 = p;
    p = writeLabel(&pkt_raw, p, "edge");
    p = writeLabel(&pkt_raw, p, "cdn");
    pkt_raw[p] = 0xc0;
    pkt_raw[p + 1] = @truncate(off_example);
    p += 2;

    // Offset q3: "ns1.sub" + ptr(off_org)
    const q3 = p;
    p = writeLabel(&pkt_raw, p, "ns1");
    p = writeLabel(&pkt_raw, p, "sub");
    pkt_raw[p] = 0xc0;
    pkt_raw[p + 1] = @truncate(off_org);
    p += 2;

    // Offset q4: "mail" + ptr(q1) (chained compression jump)
    const q4 = p;
    p = writeLabel(&pkt_raw, p, "mail");
    pkt_raw[p] = 0xc0;
    pkt_raw[p + 1] = @truncate(q1);

    @memcpy(&pkt, &pkt_raw);

    const offsets = [5]usize{ 12, q1, q2, q3, q4 };
    var acc: u32 = 2166136261;

    var round: u32 = 0;
    while (round < 64) : (round += 1) {
        var qi: usize = 0;
        while (qi < 5) : (qi += 1) {
            var cur = offsets[qi];
            var out_len: usize = 0;
            var jumps: u32 = 0;
            while (cur < PKT_SIZE and jumps < 8) {
                const b = pkt[cur];
                if (b == 0) break;
                if ((b & 0xc0) == 0xc0) {
                    if (cur + 1 >= PKT_SIZE) break;
                    const ptr_off: usize = ((@as(usize, b & 0x3f) << 8) | @as(usize, pkt[cur + 1]));
                    if (ptr_off >= PKT_SIZE) break;
                    cur = ptr_off;
                    jumps += 1;
                } else {
                    const llen: usize = b;
                    cur += 1;
                    if (cur + llen > PKT_SIZE or out_len + llen + 1 > 128) break;
                    var c: usize = 0;
                    while (c < llen) : (c += 1) {
                        name_out[out_len] = pkt[cur + c];
                        out_len += 1;
                    }
                    name_out[out_len] = '.';
                    out_len += 1;
                    cur += llen;
                }
            }
            var k: usize = 0;
            while (k < out_len) : (k += 1) {
                acc = (acc ^ @as(u32, name_out[k])) *% 16777619;
            }
            acc = (acc ^ jumps) *% 16777619;
        }
    }
    return acc;
}
