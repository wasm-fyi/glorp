module lidar_gen;

import arena;

extern(C) void simd_quantize_coords(
    const float* xs, const float* ys, const float* zs,
    uint* qx, uint* qy, uint* qz,
    uint count,
    float ox, float oy, float oz,
    float inv_scale
) @nogc nothrow;

struct QuantizedCloud {
    uint[] qx;
    uint[] qy;
    uint[] qz;
    size_t count;
}

private uint lcgNext(ref ulong s) @nogc nothrow {
    s = s * 6364136223846793005uL + 1442695040888963407uL;
    return cast(uint)(s >> 32);
}

private float unitF32(ref ulong s) @nogc nothrow {
    return cast(float)(lcgNext(s) & 0xFFFFFFu) / 16777216.0f;
}

/// Generates a 65,536-point Urban Street Canyon LiDAR scan and quantizes via Wasm 3.0 relaxed-simd.
QuantizedCloud generateUrbanLidarScan(Arena* a) @nogc nothrow {
    enum size_t N = 65536;
    auto xs = a.allocSlice!float(N);
    auto ys = a.allocSlice!float(N);
    auto zs = a.allocSlice!float(N);
    auto qx = a.allocSlice!uint(N);
    auto qy = a.allocSlice!uint(N);
    auto qz = a.allocSlice!uint(N);

    ulong rng = 0x11DA_C174_2026_0001uL;

    for (size_t i = 0; i < N; i++) {
        uint region = cast(uint)(i % 16);
        float x, y, z;
        if (region < 7) {
            // Roadway asphalt plane with subtle crown & lane markings
            x = unitF32(rng) * 80.0f;
            y = 14.0f + unitF32(rng) * 12.0f;
            float dx = (y - 20.0f) / 6.0f;
            z = 0.15f * (1.0f - dx * dx) + (unitF32(rng) - 0.5f) * 0.04f;
        } else if (region < 12) {
            // Left and right building facades with window recess ledges
            bool left = (region & 1) == 0;
            x = unitF32(rng) * 80.0f;
            z = unitF32(rng) * 28.0f;
            float ledge = ((cast(int)(z * 0.6f) & 1) == 0) ? 0.0f : 0.35f;
            y = left ? (11.5f - ledge + (unitF32(rng) - 0.5f) * 0.06f)
                     : (28.5f + ledge + (unitF32(rng) - 0.5f) * 0.06f);
        } else if (region < 14) {
            // Parked vehicles along curb
            uint car = cast(uint)(i % 6);
            float cx = 8.0f + car * 12.5f;
            x = cx + unitF32(rng) * 4.4f;
            y = 13.0f + unitF32(rng) * 2.1f;
            z = (unitF32(rng) < 0.4f) ? 0.65f : 1.45f;
            z += (unitF32(rng) - 0.5f) * 0.08f;
        } else {
            // Street tree canopies
            uint tree_id = cast(uint)(i % 5);
            float tx = 6.0f + tree_id * 16.0f;
            float ty = 26.8f;
            float tz = 5.2f;
            float u = (unitF32(rng) - 0.5f) * 2.0f;
            float v = (unitF32(rng) - 0.5f) * 2.0f;
            float w = (unitF32(rng) - 0.5f) * 2.0f;
            x = tx + u * 2.4f;
            y = ty + v * 2.4f;
            z = tz + w * 2.2f;
        }
        xs[i] = x;
        ys[i] = y;
        zs[i] = z;
    }

    // 80m cube mapped to 12-bit [0, 4095] (~2 cm LiDAR quantization resolution)
    simd_quantize_coords(
        xs.ptr, ys.ptr, zs.ptr,
        qx.ptr, qy.ptr, qz.ptr,
        cast(uint)N,
        0.0f, 0.0f, -1.0f,
        4095.0f / 80.0f
    );

    return QuantizedCloud(qx, qy, qz, N);
}

/// Generates a 49,152-point Rolling Terrain + Cliff Ridge LiDAR scan.
QuantizedCloud generateTerrainLidarScan(Arena* a) @nogc nothrow {
    enum size_t N = 49152;
    auto xs = a.allocSlice!float(N);
    auto ys = a.allocSlice!float(N);
    auto zs = a.allocSlice!float(N);
    auto qx = a.allocSlice!uint(N);
    auto qy = a.allocSlice!uint(N);
    auto qz = a.allocSlice!uint(N);

    ulong rng = 0x7E99_A140_2026_0002uL;
    for (size_t i = 0; i < N; i++) {
        float x = unitF32(rng) * 64.0f;
        float y = unitF32(rng) * 64.0f;
        // Piecewise sloped ridge + plateau + ravine
        float ridge = (x > 28.0f && x < 42.0f) ? (x - 28.0f) * 1.15f : ((x >= 42.0f) ? 16.1f : 0.0f);
        float slope = 0.22f * y + 0.08f * ((cast(int)x) & 7);
        float noise = (unitF32(rng) - 0.5f) * 0.12f;
        xs[i] = x;
        ys[i] = y;
        zs[i] = 2.0f + ridge + slope + noise;
    }

    simd_quantize_coords(
        xs.ptr, ys.ptr, zs.ptr,
        qx.ptr, qy.ptr, qz.ptr,
        cast(uint)N,
        0.0f, 0.0f, 0.0f,
        4095.0f / 64.0f
    );

    return QuantizedCloud(qx, qy, qz, N);
}
