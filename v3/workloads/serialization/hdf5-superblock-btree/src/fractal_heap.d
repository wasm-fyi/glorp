module fractal_heap;

import hdf5_types;

// HDF5 Fractal Heap (FRHP header + FHDB direct block) for variable-length metadata & link names
struct FractalHeap {
    ulong frhp_addr;
    ulong fhdb_addr;
    uint block_size;
    uint write_cursor;
    uint managed_objects;

    void init(H5Buffer* buf, uint dblock_size) {
        block_size = dblock_size;
        managed_objects = 0;
        frhp_addr = buf.allocBlock(146, 8);
        fhdb_addr = buf.allocBlock(dblock_size, 8);

        // Initialize FHDB direct block header (21 bytes: sig[4] + ver[1] + heap_addr[8] + offset[4] + csum[4])
        ubyte* dp = buf.data + fhdb_addr;
        memcpy(dp, SIG_FHDB.ptr, 4);
        dp[4] = 0; // version 0
        writeU64LE(dp + 5, frhp_addr);
        writeU32LE(dp + 13, 0); // block offset
        write_cursor = 21;
    }

    // Returns 7-byte HDF5 Managed Heap ID packed into a ulong (flags[1]=0, offset[4], len[2])
    ulong insertObject(H5Buffer* buf, const(ubyte)* obj, ushort obj_len) {
        if (write_cursor + obj_len > block_size) return H5_UNDEF64;
        ubyte* dp = buf.data + fhdb_addr;
        memcpy(dp + write_cursor, obj, obj_len);
        uint offset_in_block = write_cursor;
        write_cursor += obj_len;
        managed_objects++;

        ulong id = 0;
        id |= cast(ulong)(offset_in_block & 0xFFFFFFFFu) << 8;
        id |= cast(ulong)obj_len << 40;
        return id;
    }

    ulong finalize(H5Buffer* buf) {
        // Compute FHDB lookup3 checksum over header + payload up to write_cursor (stored at dp + 17)
        ubyte* dp = buf.data + fhdb_addr;
        // Zero checksum field at 17..20 before hashing header+payload
        writeU32LE(dp + 17, 0);
        uint d_csum = hdf5Lookup3(dp, write_cursor);
        writeU32LE(dp + 17, d_csum);

        // Populate FRHP Fractal Heap Header (146 bytes)
        ubyte* hp = buf.data + frhp_addr;
        memcpy(hp, SIG_FRHP.ptr, 4);
        hp[4] = 0; // version 0
        writeU16LE(hp + 5, 7); // heap_id_len = 7
        writeU16LE(hp + 7, 0); // io_filter_len = 0
        hp[9] = 0x02;          // flags: checksum direct blocks
        writeU32LE(hp + 10, block_size); // max_size of managed objects
        writeU64LE(hp + 14, H5_UNDEF64); // next_huge_id
        writeU64LE(hp + 22, H5_UNDEF64); // btree_huge_addr
        writeU64LE(hp + 30, cast(ulong)(block_size - write_cursor)); // free_space
        writeU64LE(hp + 38, H5_UNDEF64); // free_space_mgr_addr
        writeU64LE(hp + 46, cast(ulong)block_size); // managed_space
        writeU64LE(hp + 54, cast(ulong)write_cursor); // alloc_managed_space
        writeU64LE(hp + 62, 0); // dblock_alloc_iter
        writeU64LE(hp + 70, cast(ulong)managed_objects);
        writeU64LE(hp + 78, 0); // huge_space
        writeU64LE(hp + 86, 0); // huge_objects
        writeU64LE(hp + 94, 0); // tiny_space
        writeU64LE(hp + 102, 0); // tiny_objects
        writeU16LE(hp + 110, 4); // table_width
        writeU64LE(hp + 112, cast(ulong)block_size); // starting_block_size
        writeU64LE(hp + 120, cast(ulong)block_size); // max_dblock_size
        writeU16LE(hp + 128, 0); // cur_max_rows
        writeU64LE(hp + 130, fhdb_addr); // root_block_addr
        writeU16LE(hp + 138, 0); // cur_rows_in_root
        writeU16LE(hp + 140, cast(ushort)write_cursor); // stored valid bytes marker for verification

        uint h_csum = hdf5Lookup3(hp, 142);
        writeU32LE(hp + 142, h_csum);
        return frhp_addr;
    }

    bool readObject(const(ubyte)* file_base, ulong file_len, ulong frhp, ulong heap_id,
                    ubyte* out_buf, ushort* out_len) const {
        if (frhp + 146 > file_len) return false;
        const(ubyte)* hp = file_base + frhp;
        if (hp[0] != 'F' || hp[1] != 'R' || hp[2] != 'H' || hp[3] != 'P') return false;
        if (hdf5Lookup3(hp, 142) != readU32LE(hp + 142)) return false;

        ulong dblock_addr = readU64LE(hp + 130);
        uint valid_len = readU16LE(hp + 140);
        uint bsize = readU32LE(hp + 10);
        if (dblock_addr + bsize > file_len || valid_len > bsize) return false;

        uint off = cast(uint)((heap_id >> 8) & 0xFFFFFFFFu);
        ushort len = cast(ushort)((heap_id >> 40) & 0xFFFFu);
        if (off < 21 || off + len > valid_len) return false;

        memcpy(out_buf, file_base + dblock_addr + off, len);
        *out_len = len;
        return true;
    }
}
