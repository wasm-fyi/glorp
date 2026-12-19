module main;

import hdf5_types;
import dataset;

pragma(inline, true)
ulong fnvMix(ulong h, ulong v) {
    return (h ^ v) * 0x100000001b3UL;
}

private void writeSuperblockV2(H5Buffer* buf, ulong root_ohdr_addr) {
    // Superblock v2 at offset 0 (48 bytes)
    ubyte* sb = buf.data;
    memcpy(sb, H5_SIG.ptr, 8);
    sb[8] = 2;  // superblock version 2
    sb[9] = 8;  // size of offsets (64-bit)
    sb[10] = 8; // size of lengths (64-bit)
    sb[11] = 0; // file consistency flags
    writeU64LE(sb + 12, 0UL);             // base address
    writeU64LE(sb + 20, H5_UNDEF64);      // superblock extension address
    writeU64LE(sb + 28, buf.len);         // EOF address
    writeU64LE(sb + 36, root_ohdr_addr);  // root group object header address
    uint csum = hdf5Lookup3(sb, 44);
    writeU32LE(sb + 44, csum);
}

private bool verifySuperblockV2(const(ubyte)* file_base, ulong file_len, H5SuperblockV2* out_sb) {
    if (file_len < 48) return false;
    for (int i = 0; i < 8; i++) {
        if (file_base[i] != H5_SIG[i]) return false;
    }
    if (file_base[8] != 2 || file_base[9] != 8 || file_base[10] != 8) return false;
    if (hdf5Lookup3(file_base, 44) != readU32LE(file_base + 44)) return false;

    out_sb.version_ = file_base[8];
    out_sb.size_of_offsets = file_base[9];
    out_sb.size_of_lengths = file_base[10];
    out_sb.consistency_flags = file_base[11];
    out_sb.base_addr = readU64LE(file_base + 12);
    out_sb.sb_ext_addr = readU64LE(file_base + 20);
    out_sb.eof_addr = readU64LE(file_base + 28);
    out_sb.root_ohdr_addr = readU64LE(file_base + 36);
    out_sb.checksum = readU32LE(file_base + 44);
    return out_sb.eof_addr == file_len;
}

private ulong writeRootGroupOhdr(H5Buffer* buf, ulong ds0_ohdr, ulong ds1_ohdr) {
    ulong root = buf.allocBlock(96, 8);
    ubyte* p = buf.data + root;
    memcpy(p, SIG_OHDR.ptr, 4);
    p[4] = 2;
    p[5] = 0x00;

    uint pos = 7;
    // Link 1: "radiance_3d" -> ds0_ohdr
    static immutable string L0 = "radiance_3d";
    writeU16LE(p + pos, H5O_MSG_LINK);
    writeU16LE(p + pos + 2, cast(ushort)(11 + L0.length));
    p[pos + 4] = 0;
    pos += 5;
    p[pos] = 1; // version 1
    p[pos + 1] = 0x00;
    p[pos + 2] = cast(ubyte)L0.length;
    memcpy(p + pos + 3, L0.ptr, L0.length);
    writeU64LE(p + pos + 3 + L0.length, ds0_ohdr);
    pos += 11 + L0.length;

    // Link 2: "telemetry_2d" -> ds1_ohdr
    static immutable string L1 = "telemetry_2d";
    writeU16LE(p + pos, H5O_MSG_LINK);
    writeU16LE(p + pos + 2, cast(ushort)(11 + L1.length));
    p[pos + 4] = 0;
    pos += 5;
    p[pos] = 1;
    p[pos + 1] = 0x00;
    p[pos + 2] = cast(ubyte)L1.length;
    memcpy(p + pos + 3, L1.ptr, L1.length);
    writeU64LE(p + pos + 3 + L1.length, ds1_ohdr);
    pos += 11 + L1.length;

    p[6] = cast(ubyte)(pos - 7);
    uint csum = hdf5Lookup3(p, pos);
    writeU32LE(p + pos, csum);
    return root;
}

extern(C) ulong benchmark() {
    glorp_heap_reset();
    hdf5_mem_reset();

    enum ulong FILE_CAP = 1024UL * 1024UL;
    ubyte* file_mem = cast(ubyte*)glorp_malloc(FILE_CAP);
    if (file_mem is null) return 0xDEAD5001UL;

    H5Buffer buf;
    buf.init(file_mem, FILE_CAP);
    buf.allocBlock(48, 8); // Reserve Superblock v2 at offset 0

    // Dataset 1: 3D float32 [16 x 32 x 32] tiled into [4 x 8 x 8] (64 chunks -> 2-level B-tree v2!)
    DatasetSpec spec0;
    spec0.name = "radiance_3d";
    spec0.ndims = 3;
    spec0.dims = [16u, 32u, 32u];
    spec0.chunk_dims = [4u, 8u, 8u];
    spec0.elem_bytes = 4;
    spec0.is_float = true;
    spec0.seed = 0x484446355F334431UL;

    // Dataset 2: 2D int64 [64 x 64] tiled into [16 x 16] (16 chunks)
    DatasetSpec spec1;
    spec1.name = "telemetry_2d";
    spec1.ndims = 2;
    spec1.dims = [64u, 64u, 1u];
    spec1.chunk_dims = [16u, 16u, 1u];
    spec1.elem_bytes = 8;
    spec1.is_float = false;
    spec1.seed = 0x484446355F324432UL;

    DatasetArtifact art0 = writeChunkedDataset(&buf, &spec0);
    DatasetArtifact art1 = writeChunkedDataset(&buf, &spec1);
    ulong root_ohdr = writeRootGroupOhdr(&buf, art0.ohdr_addr, art1.ohdr_addr);
    writeSuperblockV2(&buf, root_ohdr);

    // Full HDF5 v2 file verification pass
    H5SuperblockV2 sb;
    if (!verifySuperblockV2(buf.data, buf.len, &sb)) return 0xBAD5002UL;

    ulong d0_digest = verifyDatasetRoundTrip(buf.data, buf.len, &spec0, &art0);
    if (d0_digest == 0) return 0xBAD5003UL;

    ulong d1_digest = verifyDatasetRoundTrip(buf.data, buf.len, &spec1, &art1);
    if (d1_digest == 0) return 0xBAD5004UL;

    ulong file_xxh = XXH64(buf.data, buf.len, 0x48444635UL);

    ulong digest = 14695981039346656037UL;
    digest = fnvMix(digest, buf.len);
    digest = fnvMix(digest, sb.eof_addr);
    digest = fnvMix(digest, sb.root_ohdr_addr);
    digest = fnvMix(digest, art0.total_comp_bytes);
    digest = fnvMix(digest, art1.total_comp_bytes);
    digest = fnvMix(digest, d0_digest);
    digest = fnvMix(digest, d1_digest);
    digest = fnvMix(digest, file_xxh);
    digest = fnvMix(digest, size_t.sizeof); // Confirms 64-bit pointers in memory64
    return digest;
}
