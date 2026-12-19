module btree_v2;

import hdf5_types;

// B-tree v2 Type 11 record: Chunked raw data with filter mask & scaled coordinates (ndims <= 3)
struct Bt2ChunkRecord {
    ulong linear_key;   // Row-major linear chunk key for O(log N) ordering
    ulong chunk_addr;   // 64-bit file offset in memory64
    uint chunk_size;    // Compressed chunk byte size
    uint filter_mask;   // Filter bypass mask (0 = all filters active)
    uint[3] scaled;     // Scaled chunk coordinates (d0, d1, d2)
}

enum size_t BT2_LEAF_CAP = 16;
enum size_t BT2_MAX_LEAVES = 16;

// In-memory B-tree v2 builder that serializes genuine HDF5 BTHD / BTIN / BTLF blocks in memory64
struct Bt2Index {
    Bt2ChunkRecord* records;
    uint count;
    uint cap;
    ubyte ndims;
    uint node_size;
    ulong bthd_addr;
    ulong root_addr;
    ushort depth;

    void init(uint max_records, ubyte dims, uint nsize) {
        cap = max_records;
        count = 0;
        ndims = dims;
        node_size = nsize;
        records = cast(Bt2ChunkRecord*)glorp_malloc(max_records * Bt2ChunkRecord.sizeof);
        bthd_addr = H5_UNDEF64;
        root_addr = H5_UNDEF64;
        depth = 0;
    }

    void insert(const(Bt2ChunkRecord)* rec) {
        if (count >= cap) return;
        // Insertion sort by linear_key so leaf/internal nodes maintain strict B-tree key order
        uint pos = count;
        while (pos > 0 && records[pos - 1].linear_key > rec.linear_key) {
            records[pos] = records[pos - 1];
            pos--;
        }
        records[pos] = *rec;
        count++;
    }

    // Record byte size on disk: 8 (addr) + 4 (chunk_size) + 4 (filter_mask) + ndims * 4 (scaled)
    uint recordSize() const {
        return 16u + cast(uint)ndims * 4u;
    }

    private void encodeRecord(ubyte* dst, const(Bt2ChunkRecord)* r) const {
        writeU64LE(dst + 0, r.chunk_addr);
        writeU32LE(dst + 8, r.chunk_size);
        writeU32LE(dst + 12, r.filter_mask);
        for (ubyte d = 0; d < ndims; d++) {
            writeU32LE(dst + 16 + d * 4, r.scaled[d]);
        }
    }

    private void decodeRecord(const(ubyte)* src, Bt2ChunkRecord* r, const(uint)* chunk_grid) const {
        r.chunk_addr = readU64LE(src + 0);
        r.chunk_size = readU32LE(src + 8);
        r.filter_mask = readU32LE(src + 12);
        r.scaled[0] = 0; r.scaled[1] = 0; r.scaled[2] = 0;
        for (ubyte d = 0; d < ndims; d++) {
            r.scaled[d] = readU32LE(src + 16 + d * 4);
        }
        if (ndims == 3) {
            r.linear_key = (cast(ulong)r.scaled[0] * chunk_grid[1] + r.scaled[1]) * chunk_grid[2] + r.scaled[2];
        } else if (ndims == 2) {
            r.linear_key = cast(ulong)r.scaled[0] * chunk_grid[1] + r.scaled[1];
        } else {
            r.linear_key = cast(ulong)r.scaled[0];
        }
    }

    ulong serialize(H5Buffer* buf) {
        uint rec_sz = recordSize();
        uint leaf_header = 6; // 'BTLF' + version(1) + type(1)
        uint leaf_max_recs = (node_size - leaf_header - 4) / rec_sz;
        if (leaf_max_recs > BT2_LEAF_CAP) leaf_max_recs = BT2_LEAF_CAP;
        if (leaf_max_recs < 4) leaf_max_recs = 4;

        uint num_leaves = (count + leaf_max_recs - 1) / leaf_max_recs;
        if (num_leaves == 0) num_leaves = 1;

        ulong[BT2_MAX_LEAVES] leaf_addrs;
        ushort[BT2_MAX_LEAVES] leaf_nrecs;
        Bt2ChunkRecord[BT2_MAX_LEAVES] sep_recs;

        // Write BTLF leaf nodes
        for (uint li = 0; li < num_leaves; li++) {
            uint start = li * leaf_max_recs;
            uint end = start + leaf_max_recs;
            if (end > count) end = count;
            ushort n = cast(ushort)(end - start);
            leaf_nrecs[li] = n;

            ulong laddr = buf.allocBlock(node_size, 8);
            leaf_addrs[li] = laddr;
            ubyte* lp = buf.data + laddr;
            memcpy(lp, SIG_BTLF.ptr, 4);
            lp[4] = 0; // version 0
            lp[5] = H5_BT2_CHUNK_FILTERED;

            uint off = 6;
            for (uint ri = start; ri < end; ri++) {
                encodeRecord(lp + off, &records[ri]);
                off += rec_sz;
            }
            // Append HDF5 lookup3 checksum at end of node data
            uint csum = hdf5Lookup3(lp, off);
            writeU32LE(lp + off, csum);

            if (li + 1 < num_leaves && end < count) {
                sep_recs[li] = records[end - 1];
            }
        }

        ushort root_nrecs = 0;
        if (num_leaves == 1) {
            depth = 0;
            root_addr = leaf_addrs[0];
            root_nrecs = leaf_nrecs[0];
        } else {
            // Write BTIN internal root node pointing to all BTLF leaves
            depth = 1;
            ulong iaddr = buf.allocBlock(node_size, 8);
            root_addr = iaddr;
            root_nrecs = cast(ushort)(num_leaves - 1);

            ubyte* ip = buf.data + iaddr;
            memcpy(ip, SIG_BTIN.ptr, 4);
            ip[4] = 0; // version 0
            ip[5] = H5_BT2_CHUNK_FILTERED;

            uint off = 6;
            for (uint k = 0; k < root_nrecs; k++) {
                encodeRecord(ip + off, &sep_recs[k]);
                off += rec_sz;
            }
            // Child pointers: 8-byte file offset + 2-byte nrecs + 4-byte total_nrecs
            for (uint c = 0; c < num_leaves; c++) {
                writeU64LE(ip + off, leaf_addrs[c]);
                writeU16LE(ip + off + 8, leaf_nrecs[c]);
                writeU32LE(ip + off + 10, leaf_nrecs[c]);
                off += 14;
            }
            uint csum = hdf5Lookup3(ip, off);
            writeU32LE(ip + off, csum);
        }

        // Write BTHD (B-tree v2 Header: 38 bytes)
        bthd_addr = buf.allocBlock(38, 8);
        ubyte* hp = buf.data + bthd_addr;
        memcpy(hp, SIG_BTHD.ptr, 4);
        hp[4] = 0; // version
        hp[5] = H5_BT2_CHUNK_FILTERED;
        writeU32LE(hp + 6, node_size);
        writeU16LE(hp + 10, cast(ushort)rec_sz);
        writeU16LE(hp + 12, depth);
        hp[14] = 100; // split_percent
        hp[15] = 40;  // merge_percent
        writeU64LE(hp + 16, root_addr);
        writeU16LE(hp + 24, root_nrecs);
        writeU64LE(hp + 26, cast(ulong)count);
        uint hsum = hdf5Lookup3(hp, 34);
        writeU32LE(hp + 34, hsum);

        return bthd_addr;
    }

    bool searchOnDisk(const(ubyte)* file_base, ulong file_len, ulong header_addr,
                      const(uint)* chunk_grid, ulong target_key, Bt2ChunkRecord* out_rec) const {
        if (header_addr + 38 > file_len) return false;
        const(ubyte)* hp = file_base + header_addr;
        if (hp[0] != 'B' || hp[1] != 'T' || hp[2] != 'H' || hp[3] != 'D') return false;
        if (hdf5Lookup3(hp, 34) != readU32LE(hp + 34)) return false;

        uint nsize = readU32LE(hp + 6);
        uint rec_sz = readU16LE(hp + 10);
        ushort d = cast(ushort)readU16LE(hp + 12);
        ulong cur_addr = readU64LE(hp + 16);
        ushort cur_nrecs = cast(ushort)readU16LE(hp + 24);

        // Traverse BTIN levels if depth > 0
        for (ushort lvl = d; lvl > 0; lvl--) {
            if (cur_addr + nsize > file_len) return false;
            const(ubyte)* ip = file_base + cur_addr;
            if (ip[0] != 'B' || ip[1] != 'T' || ip[2] != 'I' || ip[3] != 'N') return false;

            uint sep_end = 6 + cast(uint)cur_nrecs * rec_sz;
            uint child_table_off = sep_end;
            uint total_bytes = child_table_off + (cast(uint)cur_nrecs + 1u) * 14u;
            if (hdf5Lookup3(ip, total_bytes) != readU32LE(ip + total_bytes)) return false;

            uint child_idx = cur_nrecs;
            for (uint k = 0; k < cur_nrecs; k++) {
                Bt2ChunkRecord sep;
                decodeRecord(ip + 6 + k * rec_sz, &sep, chunk_grid);
                if (target_key <= sep.linear_key) {
                    child_idx = k;
                    break;
                }
            }
            const(ubyte)* cp = ip + child_table_off + child_idx * 14u;
            cur_addr = readU64LE(cp);
            cur_nrecs = cast(ushort)readU16LE(cp + 8);
        }

        // Binary search inside BTLF leaf node
        if (cur_addr + nsize > file_len) return false;
        const(ubyte)* lp = file_base + cur_addr;
        if (lp[0] != 'B' || lp[1] != 'T' || lp[2] != 'L' || lp[3] != 'F') return false;
        uint leaf_bytes = 6 + cast(uint)cur_nrecs * rec_sz;
        if (hdf5Lookup3(lp, leaf_bytes) != readU32LE(lp + leaf_bytes)) return false;

        int lo = 0;
        int hi = cast(int)cur_nrecs - 1;
        while (lo <= hi) {
            int mid = (lo + hi) >> 1;
            Bt2ChunkRecord cand;
            decodeRecord(lp + 6 + cast(uint)mid * rec_sz, &cand, chunk_grid);
            if (cand.linear_key == target_key) {
                *out_rec = cand;
                return true;
            }
            if (cand.linear_key < target_key) {
                lo = mid + 1;
            } else {
                hi = mid - 1;
            }
        }
        return false;
    }
}
