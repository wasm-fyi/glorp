module main;

import arena;
import morton;
import lidar_gen;
import octree_codec;
import rans;

extern(C) ulong XXH64(const void* input, size_t length, ulong seed) @nogc nothrow;
extern(C) void slab_reset() @nogc nothrow;
extern(C) void slab_upload(ulong dst_slab_off, const void* src_m0, ulong len) @nogc nothrow;
extern(C) void slab_download(void* dst_m0, ulong src_slab_off, ulong len) @nogc nothrow;
extern(C) ulong slab_digest(ulong byte_len) @nogc nothrow;

private ulong runCloudCompression(Arena* a, QuantizedCloud cloud, ulong slab_offset, ulong seed, ref ulong total_compressed_end) @nogc nothrow {
    auto codes = a.allocSlice!ulong(cloud.count);
    for (size_t i = 0; i < cloud.count; i++) {
        codes[i] = encodeMorton12(cloud.qx[i], cloud.qy[i], cloud.qz[i]);
    }

    size_t unique_n = radixSortAndDeduplicate(a, codes);
    if (unique_n < 1000) return 0xDEAD_6001uL;
    auto sorted = codes[0 .. unique_n];

    // 1. Hierarchical 12-level octree occupancy prediction stream
    auto oct = encodeOctreeOccupancy(a, sorted, 12);

    // 2. Context-adaptive 32-bit rANS entropy encoding
    auto rbuf = ransEncode(a, oct.occupancy, oct.contexts);
    if (rbuf.compressed_len == 0 || rbuf.compressed_len >= oct.count * 2) {
        return 0xDEAD_6002uL;
    }

    // 3. Store compressed rANS bitstream in Wasm 3.0 Memory 1 ($bitstream) via multi-memory slab
    slab_upload(slab_offset, rbuf.bytes.ptr, rbuf.compressed_len);
    total_compressed_end = slab_offset + rbuf.compressed_len;

    // 4. Download bitstream back from Memory 1 & perform lossless rANS + octree reconstruction
    auto downloaded = a.allocSlice!ubyte(rbuf.compressed_len);
    slab_download(downloaded.ptr, slab_offset, rbuf.compressed_len);

    auto decoded_occ = a.allocSlice!ubyte(oct.count);
    if (!ransDecodeAndVerify(a, downloaded, rbuf.models, 12, unique_n, oct.count, decoded_occ)) {
        return 0xDEAD_6003uL;
    }

    for (size_t i = 0; i < oct.count; i++) {
        if (decoded_occ[i] != oct.occupancy[i]) return 0xDEAD_6004uL;
    }

    auto reconstructed = decodeOctreeMorton(a, decoded_occ, 12, unique_n);
    if (reconstructed.length != unique_n) return 0xDEAD_6005uL;
    for (size_t i = 0; i < unique_n; i++) {
        if (reconstructed[i] != sorted[i]) return 0xDEAD_6006uL;
    }

    ulong cloud_hash = XXH64(reconstructed.ptr, unique_n * ulong.sizeof, seed);
    ulong[3] meta_words = [cast(ulong)unique_n, cast(ulong)oct.count, cast(ulong)rbuf.compressed_len];
    ulong meta_hash = XXH64(meta_words.ptr, meta_words.sizeof, cloud_hash);
    return meta_hash;
}

extern(C) ulong benchmark() @nogc nothrow {
    slab_reset();

    Arena a;
    ulong[3] hashes;
    ulong slab_end1 = 0;
    ulong slab_end2 = 0;

    // Scene 1: 65,536-point Urban Street Canyon LiDAR scan
    {
        a.reset();
        auto cloud = generateUrbanLidarScan(&a);
        hashes[0] = runCloudCompression(&a, cloud, 0, 0x70C7_0001_2026_0001uL, slab_end1);
        if ((hashes[0] >> 16) == 0xDEAD_6001uL >> 16) {
            if (hashes[0] >= 0xDEAD_6000uL && hashes[0] <= 0xDEAD_6010uL) return hashes[0];
        }
    }

    // Scene 2: 49,152-point Rolling Terrain & Cliff Ridge LiDAR scan
    {
        a.reset();
        auto cloud = generateTerrainLidarScan(&a);
        ulong aligned_off = (slab_end1 + 63uL) & ~63uL;
        hashes[1] = runCloudCompression(&a, cloud, aligned_off, 0x70C7_0002_2026_0002uL, slab_end2);
        if (hashes[1] >= 0xDEAD_6000uL && hashes[1] <= 0xDEAD_6010uL) return hashes[1];
    }

    // Fold Memory 1 secondary slab digest over compressed bitstreams
    hashes[2] = slab_digest(slab_end2);

    return XXH64(hashes.ptr, hashes.sizeof, 0x0C72_EE64_2026_0006uL);
}
