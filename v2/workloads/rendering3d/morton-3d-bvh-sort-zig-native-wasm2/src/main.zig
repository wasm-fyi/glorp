const NOBJ: usize = 512;

var codes_src: [NOBJ]u32 = undefined;
var codes: [NOBJ]u32 = undefined;
var tmp_codes: [NOBJ]u32 = undefined;
var counts: [256]u32 = undefined;

fn expandBits10(v_in: u32) u32 {
    var v = v_in & 0x3ff;
    v = (v | (v << 16)) & 0x030000ff;
    v = (v | (v << 8)) & 0x0300f00f;
    v = (v | (v << 4)) & 0x030c30c3;
    v = (v | (v << 2)) & 0x09249249;
    return v;
}

fn morton3D(x: u32, y: u32, z: u32) u32 {
    return (expandBits10(x) << 2) | (expandBits10(y) << 1) | expandBits10(z);
}

export fn benchmark() u32 {
    var seed: u32 = 0x6d6f7274;
    var i: usize = 0;
    while (i < NOBJ) : (i += 1) {
        seed = seed *% 1664525 +% 1013904223;
        const x = (seed >> 22) & 0x3ff;
        seed = seed *% 1664525 +% 1013904223;
        const y = (seed >> 22) & 0x3ff;
        seed = seed *% 1664525 +% 1013904223;
        const z = (seed >> 22) & 0x3ff;
        codes_src[i] = morton3D(x, y, z);
    }

    @memcpy(&codes, &codes_src);

    // 4-pass LSD radix sort (8 bits per pass) for 30-bit Morton codes
    var pass: u5 = 0;
    while (pass < 4) : (pass += 1) {
        const shift: u5 = pass * 8;
        var b: usize = 0;
        while (b < 256) : (b += 1) {
            counts[b] = 0;
        }
        i = 0;
        while (i < NOBJ) : (i += 1) {
            const bucket: usize = @intCast((codes[i] >> shift) & 0xff);
            counts[bucket] +%= 1;
        }
        var sum: u32 = 0;
        b = 0;
        while (b < 256) : (b += 1) {
            const c = counts[b];
            counts[b] = sum;
            sum +%= c;
        }
        i = 0;
        while (i < NOBJ) : (i += 1) {
            const val = codes[i];
            const bucket: usize = @intCast((val >> shift) & 0xff);
            const dst: usize = @intCast(counts[bucket]);
            tmp_codes[dst] = val;
            counts[bucket] +%= 1;
        }
        @memcpy(&codes, &tmp_codes);
    }

    var acc: u32 = 2166136261;
    i = 0;
    while (i < NOBJ) : (i += 1) {
        acc = (acc ^ codes[i]) *% 16777619;
    }
    return acc;
}
