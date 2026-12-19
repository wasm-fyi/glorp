module dataset;

import hdf5_types;
import btree_v2;
import fractal_heap;

struct DatasetSpec {
    string name;
    ubyte ndims;
    uint[3] dims;
    uint[3] chunk_dims;
    ubyte elem_bytes;
    bool is_float;
    ulong seed;
}

struct DatasetArtifact {
    ulong ohdr_addr;
    ulong bthd_addr;
    ulong frhp_addr;
    ulong[4] attr_heap_ids;
    uint total_chunks;
    uint[3] chunk_grid;
    ulong total_raw_bytes;
    ulong total_comp_bytes;
    ulong raw_xxh;
}

private ulong writeDatasetObjectHeader(H5Buffer* buf, const(DatasetSpec)* spec,
                                       ulong bthd_addr, ulong frhp_addr, const(ulong)* attr_ids) {
    // Build OHDR v2 object header containing Dataspace (0x01), Datatype (0x03),
    // Layout Chunked (0x08), Filter Pipeline (0x0B), and Fractal-Heap Attribute Refs (0x0C)
    ulong ohdr = buf.allocBlock(256, 8);
    ubyte* p = buf.data + ohdr;
    memcpy(p, SIG_OHDR.ptr, 4);
    p[4] = 2;    // version 2
    p[5] = 0x01; // flags: 1-byte chunk size + creation order
    uint pos = 7; // chunk0 size filled at p[6]

    // Msg 1: Dataspace (type=1, size=4 + 8*ndims)
    ushort ds_len = cast(ushort)(4 + spec.ndims * 8);
    writeU16LE(p + pos, H5O_MSG_DATASPACE);
    writeU16LE(p + pos + 2, ds_len);
    p[pos + 4] = 0;
    pos += 5;
    p[pos] = 2; // version 2
    p[pos + 1] = spec.ndims;
    p[pos + 2] = 0;
    p[pos + 3] = 0;
    for (ubyte d = 0; d < spec.ndims; d++) {
        writeU64LE(p + pos + 4 + d * 8, spec.dims[d]);
    }
    pos += ds_len;

    // Msg 2: Datatype (IEEE f32 or i64 LE, 8 bytes)
    writeU16LE(p + pos, H5O_MSG_DATATYPE);
    writeU16LE(p + pos + 2, 8);
    p[pos + 4] = 0;
    pos += 5;
    p[pos] = spec.is_float ? 0x11 : 0x10; // class 1 (float) or 0 (fixed) + version 1
    p[pos + 1] = 0;
    p[pos + 2] = 0;
    p[pos + 3] = 0;
    writeU32LE(p + pos + 4, spec.elem_bytes);
    pos += 8;

    // Msg 3: DataLayout Chunked + B-tree v2 (8 + 8 + 4*ndims)
    ushort dl_len = cast(ushort)(12 + spec.ndims * 4);
    writeU16LE(p + pos, H5O_MSG_LAYOUT);
    writeU16LE(p + pos + 2, dl_len);
    p[pos + 4] = 0;
    pos += 5;
    p[pos] = 4; // layout v4
    p[pos + 1] = 2; // H5D_CHUNKED
    p[pos + 2] = 2; // B-tree v2 indexing
    p[pos + 3] = spec.ndims;
    for (ubyte d = 0; d < spec.ndims; d++) {
        writeU32LE(p + pos + 4 + d * 4, spec.chunk_dims[d]);
    }
    writeU64LE(p + pos + 4 + spec.ndims * 4, bthd_addr);
    pos += dl_len;

    // Msg 4: Filter Pipeline (LZ4 + Fletcher32)
    writeU16LE(p + pos, H5O_MSG_FILTER);
    writeU16LE(p + pos + 2, 16);
    p[pos + 4] = 0;
    pos += 5;
    p[pos] = 2; // version 2
    p[pos + 1] = 2; // 2 filters
    writeU16LE(p + pos + 2, H5Z_FILTER_LZ4);
    writeU16LE(p + pos + 4, 0);
    writeU16LE(p + pos + 6, 0);
    writeU16LE(p + pos + 8, H5Z_FILTER_FLETCHER32);
    writeU16LE(p + pos + 10, 0);
    writeU16LE(p + pos + 12, 0);
    writeU16LE(p + pos + 14, 0);
    pos += 16;

    // Msg 5: Fractal Heap metadata reference message (16 bytes)
    writeU16LE(p + pos, H5O_MSG_ATTRIBUTE);
    writeU16LE(p + pos + 2, 24);
    p[pos + 4] = 0;
    pos += 5;
    writeU64LE(p + pos, frhp_addr);
    writeU64LE(p + pos + 8, attr_ids[0]);
    writeU64LE(p + pos + 16, attr_ids[1]);
    pos += 24;

    p[6] = cast(ubyte)(pos - 7); // chunk#0 payload size
    uint csum = hdf5Lookup3(p, pos);
    writeU32LE(p + pos, csum);
    return ohdr;
}

DatasetArtifact writeChunkedDataset(H5Buffer* buf, const(DatasetSpec)* spec) {
    DatasetArtifact art;
    memset(&art, 0, DatasetArtifact.sizeof);

    uint[3] grid = [1u, 1u, 1u];
    uint total_chunks = 1;
    uint chunk_elems = 1;
    for (ubyte d = 0; d < spec.ndims; d++) {
        grid[d] = (spec.dims[d] + spec.chunk_dims[d] - 1) / spec.chunk_dims[d];
        total_chunks *= grid[d];
        chunk_elems *= spec.chunk_dims[d];
    }
    art.total_chunks = total_chunks;
    art.chunk_grid = grid;

    uint chunk_raw_bytes = chunk_elems * spec.elem_bytes;
    ubyte* raw_chunk = cast(ubyte*)glorp_malloc(chunk_raw_bytes);
    int comp_cap = cast(int)(chunk_raw_bytes + 512);
    ubyte* comp_chunk = cast(ubyte*)glorp_malloc(cast(size_t)comp_cap);

    // Build Fractal Heap for dataset metadata attributes
    FractalHeap fheap;
    fheap.init(buf, 512);
    static immutable string[2] kAttrMeta = [
        "units=kelvin;standard_name=brightness_temperature;compressor=lz4",
        "coords=time_lat_lon;checksum=fletcher32;mem64_layout=btree_v2"
    ];
    art.attr_heap_ids[0] = fheap.insertObject(buf, cast(const(ubyte)*)kAttrMeta[0].ptr, cast(ushort)kAttrMeta[0].length);
    art.attr_heap_ids[1] = fheap.insertObject(buf, cast(const(ubyte)*)kAttrMeta[1].ptr, cast(ushort)kAttrMeta[1].length);
    art.frhp_addr = fheap.finalize(buf);

    // Build B-tree v2 index over all multidimensional chunks
    Bt2Index bt2;
    bt2.init(total_chunks, spec.ndims, 512);

    ulong raw_digest = 14695981039346656037UL;
    uint cz_max = spec.ndims >= 3 ? grid[0] : 1u;
    uint cy_max = spec.ndims >= 2 ? grid[spec.ndims == 3 ? 1 : 0] : 1u;
    uint cx_max = grid[spec.ndims - 1];

    // Write chunks in interleaved Z-order / Morton-like permutation so B-tree v2 insertion exercises sorting & splitting
    for (uint cz = 0; cz < cz_max; cz++) {
        for (uint cy = 0; cy < cy_max; cy++) {
            for (uint cx = 0; cx < cx_max; cx++) {
                uint[3] sc = [0u, 0u, 0u];
                ulong lkey = 0;
                if (spec.ndims == 3) {
                    sc[0] = cz; sc[1] = cy; sc[2] = cx;
                    lkey = (cast(ulong)cz * grid[1] + cy) * grid[2] + cx;
                } else if (spec.ndims == 2) {
                    sc[0] = cy; sc[1] = cx;
                    lkey = cast(ulong)cy * grid[1] + cx;
                } else {
                    sc[0] = cx;
                    lkey = cast(ulong)cx;
                }

                // Generate deterministic correlated scientific chunk payload
                ulong base = spec.seed ^ (lkey * 0x9e3779b97f4a7c15UL);
                for (uint e = 0; e < chunk_elems; e++) {
                    if (spec.is_float) {
                        uint bits = 0x41200000u + ((cast(uint)(base >> 16) + e * 7u) & 0x0FFFu);
                        writeU32LE(raw_chunk + e * 4, bits);
                    } else {
                        ulong val = ((base + e * 131UL) & 0xFFFFUL) | ((lkey & 0xFFUL) << 32);
                        writeU64LE(raw_chunk + e * 8, val);
                    }
                }

                raw_digest ^= XXH64(raw_chunk, chunk_raw_bytes, lkey);
                art.total_raw_bytes += chunk_raw_bytes;

                // Stage chunk into auxiliary memory64 $chunk_mem and compute Fletcher-32 checksum there
                hdf5_cache_write(0, raw_chunk, chunk_raw_bytes);
                uint f32 = hdf5_cache_fletcher32(0, chunk_raw_bytes);

                // Compress via vendored LZ4 and append 4-byte Fletcher-32 trailer
                int clen = LZ4_compress_default(cast(const(char)*)raw_chunk, cast(char*)comp_chunk,
                                                cast(int)chunk_raw_bytes, comp_cap - 4);
                uint final_sz = 0;
                uint fmask = 0;
                if (clen > 0 && clen + 4 < cast(int)chunk_raw_bytes) {
                    writeU32LE(comp_chunk + clen, f32);
                    final_sz = cast(uint)clen + 4u;
                    fmask = 0; // LZ4 + Fletcher32 applied
                } else {
                    memcpy(comp_chunk, raw_chunk, chunk_raw_bytes);
                    writeU32LE(comp_chunk + chunk_raw_bytes, f32);
                    final_sz = chunk_raw_bytes + 4u;
                    fmask = 1; // LZ4 bypassed, Fletcher32 active
                }

                ulong chunk_off = buf.allocBlock(final_sz, 8);
                buf.writeBytes(chunk_off, comp_chunk, final_sz);
                art.total_comp_bytes += final_sz;

                Bt2ChunkRecord rec;
                rec.linear_key = lkey;
                rec.chunk_addr = chunk_off;
                rec.chunk_size = final_sz;
                rec.filter_mask = fmask;
                rec.scaled = sc;
                bt2.insert(&rec);
            }
        }
    }

    art.raw_xxh = raw_digest;
    art.bthd_addr = bt2.serialize(buf);
    art.ohdr_addr = writeDatasetObjectHeader(buf, spec, art.bthd_addr, art.frhp_addr, art.attr_heap_ids.ptr);

    glorp_free(raw_chunk);
    glorp_free(comp_chunk);
    return art;
}

ulong verifyDatasetRoundTrip(const(ubyte)* file_base, ulong file_len,
                             const(DatasetSpec)* spec, const(DatasetArtifact)* art) {
    if (art.ohdr_addr + 256 > file_len) return 0;
    const(ubyte)* op = file_base + art.ohdr_addr;
    if (op[0] != 'O' || op[1] != 'H' || op[2] != 'D' || op[3] != 'R') return 0;
    uint payload_sz = op[6];
    uint ohdr_end = 7 + payload_sz;
    if (hdf5Lookup3(op, ohdr_end) != readU32LE(op + ohdr_end)) return 0;

    // Verify Fractal Heap attributes
    FractalHeap fheap;
    ubyte[128] attr_buf;
    ushort attr_len = 0;
    ulong digest = 14695981039346656037UL;
    if (!fheap.readObject(file_base, file_len, art.frhp_addr, art.attr_heap_ids[0], attr_buf.ptr, &attr_len)) return 0;
    digest ^= XXH64(attr_buf.ptr, attr_len, 0xA771);
    if (!fheap.readObject(file_base, file_len, art.frhp_addr, art.attr_heap_ids[1], attr_buf.ptr, &attr_len)) return 0;
    digest ^= XXH64(attr_buf.ptr, attr_len, 0xA772);

    // Query every chunk via on-disk B-tree v2 (BTHD -> BTIN -> BTLF), decompress & verify Fletcher32 in $chunk_mem
    uint chunk_elems = 1;
    for (ubyte d = 0; d < spec.ndims; d++) chunk_elems *= spec.chunk_dims[d];
    uint chunk_raw_bytes = chunk_elems * spec.elem_bytes;
    ubyte* decomp = cast(ubyte*)glorp_malloc(chunk_raw_bytes);

    Bt2Index bt2_reader;
    bt2_reader.ndims = spec.ndims;

    ulong recon_xxh = 14695981039346656037UL;
    for (ulong k = 0; k < art.total_chunks; k++) {
        Bt2ChunkRecord rec;
        if (!bt2_reader.searchOnDisk(file_base, file_len, art.bthd_addr, art.chunk_grid.ptr, k, &rec)) {
            glorp_free(decomp);
            return 0;
        }
        if (rec.chunk_addr + rec.chunk_size > file_len || rec.chunk_size < 4) {
            glorp_free(decomp);
            return 0;
        }

        const(ubyte)* cp = file_base + rec.chunk_addr;
        uint data_sz = rec.chunk_size - 4;
        uint expected_f32 = readU32LE(cp + data_sz);

        if ((rec.filter_mask & 1u) == 0) {
            int dlen = LZ4_decompress_safe(cast(const(char)*)cp, cast(char*)decomp,
                                           cast(int)data_sz, cast(int)chunk_raw_bytes);
            if (dlen != cast(int)chunk_raw_bytes) {
                glorp_free(decomp);
                return 0;
            }
        } else {
            if (data_sz != chunk_raw_bytes) {
                glorp_free(decomp);
                return 0;
            }
            memcpy(decomp, cp, chunk_raw_bytes);
        }

        // Verify Fletcher-32 & accumulate cache hash in auxiliary memory64 $chunk_mem
        ulong cache_slot = (k & 15UL) * chunk_raw_bytes;
        hdf5_cache_write(cache_slot, decomp, chunk_raw_bytes);
        if (hdf5_cache_fletcher32(cache_slot, chunk_raw_bytes) != expected_f32) {
            glorp_free(decomp);
            return 0;
        }
        digest ^= hdf5_cache_hash64(cache_slot, chunk_raw_bytes);
        recon_xxh ^= XXH64(decomp, chunk_raw_bytes, k);
    }

    glorp_free(decomp);
    if (recon_xxh != art.raw_xxh) return 0;
    return digest ^ recon_xxh;
}
