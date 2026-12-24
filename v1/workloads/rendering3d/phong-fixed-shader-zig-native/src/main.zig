const NVERTS: usize = 512;

var norm_src: [NVERTS * 3]i32 = undefined;
var norm_buf: [NVERTS * 3]i32 = undefined;
var shade_out: [NVERTS]u32 = undefined;

fn isqrt32(n: u32) i32 {
    if (n == 0) return 1;
    var x: u32 = n;
    var y: u32 = (x + 1) >> 1;
    while (y < x) {
        x = y;
        y = (x + n / x) >> 1;
    }
    return if (x == 0) 1 else @intCast(x);
}

export fn benchmark() u32 {
    // Unit light and half-way vectors scaled by 256
    const lx: i32 = 148;
    const ly: i32 = 148;
    const lz: i32 = 148;
    const hx: i32 = 82;
    const hy: i32 = 82;
    const hz: i32 = 228;

    var seed: u32 = 0x70686f6e;
    var i: usize = 0;
    while (i < NVERTS) : (i += 1) {
        seed = seed *% 1664525 +% 1013904223;
        const nx: i32 = @as(i32, @intCast((seed >> 24) & 255)) -% 128;
        seed = seed *% 1664525 +% 1013904223;
        const ny: i32 = @as(i32, @intCast((seed >> 24) & 255)) -% 128;
        const nz: i32 = 40 +% @as(i32, @intCast((seed >> 16) & 127));
        const len = isqrt32(@intCast(nx *% nx +% ny *% ny +% nz *% nz));
        norm_src[i * 3 + 0] = @divTrunc(nx *% 256, len);
        norm_src[i * 3 + 1] = @divTrunc(ny *% 256, len);
        norm_src[i * 3 + 2] = @divTrunc(nz *% 256, len);
    }

    @memcpy(&norm_buf, &norm_src);

    var acc: u32 = 2166136261;
    i = 0;
    while (i < NVERTS) : (i += 1) {
        const nx = norm_buf[i * 3 + 0];
        const ny = norm_buf[i * 3 + 1];
        const nz = norm_buf[i * 3 + 2];

        // Lambertian diffuse: max(0, dot(N, L))
        var ndotl = @divTrunc(nx *% lx +% ny *% ly +% nz *% lz, 256);
        if (ndotl < 0) ndotl = 0;

        // Blinn-Phong specular: pow(max(0, dot(N, H)), 8)
        var ndoth = @divTrunc(nx *% hx +% ny *% hy +% nz *% hz, 256);
        if (ndoth < 0) ndoth = 0;
        const s2 = @divTrunc(ndoth *% ndoth, 256);
        const s4 = @divTrunc(s2 *% s2, 256);
        const spec = @divTrunc(s4 *% s4, 256);

        var intensity: i32 = 24 +% @divTrunc(ndotl *% 160, 256) +% @divTrunc(spec *% 96, 256);
        if (intensity > 255) intensity = 255;
        shade_out[i] = @intCast(intensity);
        acc = (acc ^ shade_out[i]) *% 16777619;
    }
    return acc;
}
