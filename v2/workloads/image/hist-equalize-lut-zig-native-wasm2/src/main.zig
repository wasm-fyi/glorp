var img: [4096]u8 = undefined;
var eq_img: [4096]u8 = undefined;
var hist: [256]u32 = undefined;
var lut: [256]u8 = undefined;

export fn benchmark() u32 {
    var seed: u32 = 0x12345678;
    var i: usize = 0;
    while (i < 4096) : (i += 1) {
        seed = seed *% 1664525 +% 1013904223;
        const x: u32 = @intCast(i & 63);
        const y: u32 = @intCast(i >> 6);
        const base: u32 = 40 +% ((x +% y) >> 1) +% ((seed >> 24) & 31);
        img[i] = @truncate(base);
    }

    i = 0;
    while (i < 256) : (i += 1) {
        hist[i] = 0;
    }

    @memcpy(&eq_img, &img);

    i = 0;
    while (i < 4096) : (i += 1) {
        hist[eq_img[i]] +%= 1;
    }

    var cdf: u32 = 0;
    var cdf_min: u32 = 0;
    i = 0;
    while (i < 256) : (i += 1) {
        cdf +%= hist[i];
        if (cdf_min == 0 and cdf > 0) {
            cdf_min = cdf;
        }
        if (cdf <= cdf_min) {
            lut[i] = 0;
        } else {
            const denom: u32 = if (4096 > cdf_min) 4096 -% cdf_min else 1;
            const mapped: u32 = ((cdf -% cdf_min) *% 255) / denom;
            lut[i] = @truncate(if (mapped > 255) 255 else mapped);
        }
    }

    var acc: u32 = 2166136261;
    i = 0;
    while (i < 4096) : (i += 1) {
        const px: u8 = lut[eq_img[i]];
        eq_img[i] = px;
        acc = (acc ^ @as(u32, px)) *% 16777619;
    }
    return acc;
}
