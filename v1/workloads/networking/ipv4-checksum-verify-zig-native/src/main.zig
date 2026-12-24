const PKTS: usize = 256;
const HDR_LEN: usize = 20;

var hdr_src: [PKTS * HDR_LEN]u8 = undefined;
var hdr_buf: [PKTS * HDR_LEN]u8 = undefined;

fn rfc1071Checksum(ptr: [*]const u8, len: usize) u16 {
    var sum: u32 = 0;
    var i: usize = 0;
    while (i + 1 < len) : (i += 2) {
        const word: u32 = (@as(u32, ptr[i]) << 8) | @as(u32, ptr[i + 1]);
        sum +%= word;
    }
    if (i < len) {
        sum +%= @as(u32, ptr[i]) << 8;
    }
    while ((sum >> 16) != 0) {
        sum = (sum & 0xffff) +% (sum >> 16);
    }
    return @truncate(~sum);
}

export fn benchmark() u32 {
    var seed: u32 = 0xc0a80101;
    var p: usize = 0;
    while (p < PKTS) : (p += 1) {
        const base = p * HDR_LEN;
        hdr_src[base + 0] = 0x45; // IPv4, IHL=5
        hdr_src[base + 1] = 0x00;
        var b: usize = 2;
        while (b < HDR_LEN) : (b += 1) {
            seed = seed *% 1664525 +% 1013904223;
            hdr_src[base + b] = @truncate(seed >> 24);
        }
        hdr_src[base + 10] = 0;
        hdr_src[base + 11] = 0;
        const csum = rfc1071Checksum(@ptrCast(&hdr_src[base]), HDR_LEN);
        hdr_src[base + 10] = @truncate(csum >> 8);
        hdr_src[base + 11] = @truncate(csum & 0xff);
        // Inject occasional corruption on every 17th packet
        if ((p % 17) == 5) {
            hdr_src[base + 15] ^= 0x01;
        }
    }

    @memcpy(&hdr_buf, &hdr_src);

    var acc: u32 = 2166136261;
    var valid_cnt: u32 = 0;
    p = 0;
    while (p < PKTS) : (p += 1) {
        const base = p * HDR_LEN;
        const verify = rfc1071Checksum(@ptrCast(&hdr_buf[base]), HDR_LEN);
        if (verify == 0) valid_cnt +%= 1;
        acc = (acc ^ @as(u32, verify) ^ @as(u32, hdr_buf[base + 10])) *% 16777619;
    }
    return acc ^ (valid_cnt << 16);
}
