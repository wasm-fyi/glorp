const NBOX: usize = 512;

var box_min_src: [NBOX * 3]i32 = undefined;
var box_min: [NBOX * 3]i32 = undefined;
var box_max: [NBOX * 3]i32 = undefined;

export fn benchmark() u32 {
    // 6 frustum planes: (nx, ny, nz, d) where nx*x + ny*y + nz*z + d >= 0 is inside
    const planes = [6][4]i32{
        .{ 1, 0, 1, 200 },   // left
        .{ -1, 0, 1, 200 },  // right
        .{ 0, 1, 1, 200 },   // bottom
        .{ 0, -1, 1, 200 },  // top
        .{ 0, 0, 1, -32 },   // near (z >= 32)
        .{ 0, 0, -1, 900 },  // far (z <= 900)
    };

    var seed: u32 = 0x66727573;
    var i: usize = 0;
    while (i < NBOX) : (i += 1) {
        seed = seed *% 1664525 +% 1013904223;
        const cx: i32 = @as(i32, @intCast((seed >> 16) & 1023)) -% 512;
        seed = seed *% 1664525 +% 1013904223;
        const cy: i32 = @as(i32, @intCast((seed >> 16) & 1023)) -% 512;
        seed = seed *% 1664525 +% 1013904223;
        const cz: i32 = @as(i32, @intCast((seed >> 16) & 1023)) -% 64;
        const ext: i32 = 12 +% @as(i32, @intCast((seed >> 26) & 31));

        box_min_src[i * 3 + 0] = cx -% ext;
        box_min_src[i * 3 + 1] = cy -% ext;
        box_min_src[i * 3 + 2] = cz -% ext;
        box_max[i * 3 + 0] = cx +% ext;
        box_max[i * 3 + 1] = cy +% ext;
        box_max[i * 3 + 2] = cz +% ext;
    }

    @memcpy(&box_min, &box_min_src);

    var acc: u32 = 2166136261;
    var visible: u32 = 0;
    i = 0;
    while (i < NBOX) : (i += 1) {
        var inside = true;
        var p: usize = 0;
        while (p < 6) : (p += 1) {
            const nx = planes[p][0];
            const ny = planes[p][1];
            const nz = planes[p][2];
            const pd = planes[p][3];
            // Positive vertex (p-vertex) along plane normal
            const px = if (nx >= 0) box_max[i * 3 + 0] else box_min[i * 3 + 0];
            const py = if (ny >= 0) box_max[i * 3 + 1] else box_min[i * 3 + 1];
            const pz = if (nz >= 0) box_max[i * 3 + 2] else box_min[i * 3 + 2];
            if (nx *% px +% ny *% py +% nz *% pz +% pd < 0) {
                inside = false;
                break;
            }
        }
        if (inside) {
            visible +%= 1;
            acc = (acc ^ @as(u32, @intCast(i)) ^ @as(u32, @bitCast(box_min[i * 3 + 2]))) *% 16777619;
        }
    }
    return acc ^ (visible << 16);
}
