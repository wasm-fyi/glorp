module zip_codec;
import zip_types;

struct ByteWriter {
    char* buf;
    usz cap;
    usz pos;
    bool err;
}

fn void bw_init(ByteWriter* w, char* buf, usz cap) {
    w.buf = buf;
    w.cap = cap;
    w.pos = 0;
    w.err = false;
}

fn void bw_u8(ByteWriter* w, char v) {
    if (w.pos >= w.cap) { w.err = true; return; }
    w.buf[w.pos++] = v;
}

fn void bw_u16(ByteWriter* w, ushort v) {
    if (w.pos + 2 > w.cap) { w.err = true; return; }
    w.buf[w.pos++] = (char)(v & 0xff);
    w.buf[w.pos++] = (char)((v >> 8) & 0xff);
}

fn void bw_u32(ByteWriter* w, uint v) {
    if (w.pos + 4 > w.cap) { w.err = true; return; }
    w.buf[w.pos++] = (char)(v & 0xff);
    w.buf[w.pos++] = (char)((v >> 8) & 0xff);
    w.buf[w.pos++] = (char)((v >> 16) & 0xff);
    w.buf[w.pos++] = (char)((v >> 24) & 0xff);
}

fn void bw_u64(ByteWriter* w, ulong v) {
    bw_u32(w, (uint)(v & 0xffffffff));
    bw_u32(w, (uint)((v >> 32) & 0xffffffff));
}

fn void bw_bytes(ByteWriter* w, char* src, usz len) {
    if (w.pos + len > w.cap) { w.err = true; return; }
    for (usz i = 0; i < len; i++) {
        w.buf[w.pos + i] = src[i];
    }
    w.pos += len;
}

fn ushort rd_u16(char* p) {
    return (ushort)((uint)(p[0] & 0xff) | ((uint)(p[1] & 0xff) << 8));
}

fn uint rd_u32(char* p) {
    return (uint)(p[0] & 0xff)
         | ((uint)(p[1] & 0xff) << 8)
         | ((uint)(p[2] & 0xff) << 16)
         | ((uint)(p[3] & 0xff) << 24);
}

fn ulong rd_u64(char* p) {
    return (ulong)rd_u32(p) | ((ulong)rd_u32(p + 4) << 32);
}

fn usz build_zip_archive(
    ZipEntryInput* inputs,
    usz count,
    char* archive_comment,
    ushort archive_comment_len,
    bool force_zip64_eocd,
    char* out_buf,
    usz out_cap,
    char* scratch_comp
) {
    ByteWriter w;
    bw_init(&w, out_buf, out_cap);

    ZipCdRecord[zip_types::MAX_ENTRIES] cd_recs;
    bool need_zip64_archive = force_zip64_eocd || count >= 0xFFFF;

    for (usz i = 0; i < count; i++) {
        ZipEntryInput* inp = &inputs[i];
        ZipCdRecord* rec = &cd_recs[i];

        uint crc = zip_types::mz_crc32(0, inp.data, (usz)inp.data_len);
        ushort chosen_method = zip_types::METHOD_STORE;
        char* payload_ptr = inp.data;
        ulong payload_len = inp.data_len;

        if (inp.data_len > 0 && (inp.method_pref == zip_types::METHOD_DEFLATE || inp.method_pref == 0xFFFF)) {
            usz csize = zip_types::tdefl_compress_mem_to_mem(
                scratch_comp,
                zip_types::MAX_SCRATCH,
                inp.data,
                (usz)inp.data_len,
                zip_types::TDEFL_DEFAULT_MAX_PROBES
            );
            if (csize > 0 && (inp.method_pref == zip_types::METHOD_DEFLATE || csize < (usz)inp.data_len)) {
                chosen_method = zip_types::METHOD_DEFLATE;
                payload_ptr = scratch_comp;
                payload_len = (ulong)csize;
            }
        }

        DosDateTime dt = zip_types::pack_dos_datetime(
            2026, 12, (uint)(1 + (i % 28)),
            (uint)((i * 3) % 24), (uint)((i * 11) % 60), (uint)((i * 14) % 60)
        );

        bool entry_z64 = inp.force_zip64 || inp.data_len >= 0xFFFFFFFF || payload_len >= 0xFFFFFFFF || w.pos >= 0xFFFFFFFF;
        if (entry_z64) need_zip64_archive = true;

        ushort flags = zip_types::FLAG_UTF8;
        if (inp.use_data_desc) flags |= zip_types::FLAG_DATA_DESC;

        ushort ver_needed = entry_z64
            ? zip_types::VERSION_NEEDED_ZIP64
            : (chosen_method == zip_types::METHOD_DEFLATE ? zip_types::VERSION_NEEDED_DEFLATE : (ushort)10);

        // Local extra field: 0x5455 Extended Timestamp (9 bytes total) + optional 0x0001 ZIP64 (20 bytes total)
        ushort lfh_extra_len = 9;
        if (entry_z64 && !inp.use_data_desc) lfh_extra_len += 20;

        ulong lfh_offset = (ulong)w.pos;

        // Write Local File Header (30 bytes + name + extra)
        bw_u32(&w, zip_types::SIG_LFH);
        bw_u16(&w, ver_needed);
        bw_u16(&w, flags);
        bw_u16(&w, chosen_method);
        bw_u16(&w, dt.dos_time);
        bw_u16(&w, dt.dos_date);
        bw_u32(&w, inp.use_data_desc ? 0 : crc);
        bw_u32(&w, inp.use_data_desc ? 0 : ((entry_z64) ? 0xFFFFFFFF : (uint)payload_len));
        bw_u32(&w, inp.use_data_desc ? 0 : ((entry_z64) ? 0xFFFFFFFF : (uint)inp.data_len));
        bw_u16(&w, inp.name_len);
        bw_u16(&w, lfh_extra_len);
        bw_bytes(&w, &inp.name[0], (usz)inp.name_len);

        // Extra 0x5455 (UT): flags=1 (mtime), mtime(4B)
        bw_u16(&w, zip_types::EXTRA_EXT_TIMESTAMP);
        bw_u16(&w, 5);
        bw_u8(&w, 1);
        bw_u32(&w, inp.mtime_unix);

        if (entry_z64 && !inp.use_data_desc) {
            bw_u16(&w, zip_types::EXTRA_ZIP64);
            bw_u16(&w, 16);
            bw_u64(&w, inp.data_len);
            bw_u64(&w, payload_len);
        }

        // Write file data
        bw_bytes(&w, payload_ptr, (usz)payload_len);

        // Write Data Descriptor if bit 3 set
        if (inp.use_data_desc) {
            bw_u32(&w, zip_types::SIG_DDESC);
            bw_u32(&w, crc);
            if (entry_z64) {
                bw_u64(&w, payload_len);
                bw_u64(&w, inp.data_len);
            } else {
                bw_u32(&w, (uint)payload_len);
                bw_u32(&w, (uint)inp.data_len);
            }
        }

        // Store CD record
        rec.version_made_by = zip_types::VERSION_MADE_BY_UNIX;
        rec.version_needed = ver_needed;
        rec.flags = flags;
        rec.method = chosen_method;
        rec.mod_time = dt.dos_time;
        rec.mod_date = dt.dos_date;
        rec.crc32 = crc;
        rec.comp_size = payload_len;
        rec.uncomp_size = inp.data_len;
        rec.local_hdr_offset = lfh_offset;
        rec.disk_number_start = 0;
        rec.internal_attr = 0;
        rec.external_attr = inp.external_attr;
        rec.mtime_unix = inp.mtime_unix;
        rec.has_zip64_extra = entry_z64;
        rec.has_ext_ts = true;
        rec.name_len = inp.name_len;
        for (usz k = 0; k < (usz)inp.name_len; k++) rec.name[k] = inp.name[k];
        rec.comment_len = inp.comment_len;
        for (usz k = 0; k < (usz)inp.comment_len; k++) rec.comment[k] = inp.comment[k];
    }

    // Write Central Directory File Headers
    ulong cd_start = (ulong)w.pos;
    for (usz i = 0; i < count; i++) {
        ZipCdRecord* rec = &cd_recs[i];
        ushort cd_extra_len = 9; // 0x5455 UT in CD (flags + mtime)
        if (rec.has_zip64_extra) cd_extra_len += 28; // 4B header + 3 * 8B (uncomp, comp, lfh_off)

        bw_u32(&w, zip_types::SIG_CDFH);
        bw_u16(&w, rec.version_made_by);
        bw_u16(&w, rec.version_needed);
        bw_u16(&w, rec.flags);
        bw_u16(&w, rec.method);
        bw_u16(&w, rec.mod_time);
        bw_u16(&w, rec.mod_date);
        bw_u32(&w, rec.crc32);
        bw_u32(&w, rec.has_zip64_extra ? 0xFFFFFFFF : (uint)rec.comp_size);
        bw_u32(&w, rec.has_zip64_extra ? 0xFFFFFFFF : (uint)rec.uncomp_size);
        bw_u16(&w, rec.name_len);
        bw_u16(&w, cd_extra_len);
        bw_u16(&w, rec.comment_len);
        bw_u16(&w, (ushort)0); // disk number start
        bw_u16(&w, rec.internal_attr);
        bw_u32(&w, rec.external_attr);
        bw_u32(&w, rec.has_zip64_extra ? 0xFFFFFFFF : (uint)rec.local_hdr_offset);

        bw_bytes(&w, &rec.name[0], (usz)rec.name_len);

        // 0x5455 UT
        bw_u16(&w, zip_types::EXTRA_EXT_TIMESTAMP);
        bw_u16(&w, 5);
        bw_u8(&w, 1);
        bw_u32(&w, rec.mtime_unix);

        // 0x0001 ZIP64 Extended Information Extra Field
        if (rec.has_zip64_extra) {
            bw_u16(&w, zip_types::EXTRA_ZIP64);
            bw_u16(&w, 24);
            bw_u64(&w, rec.uncomp_size);
            bw_u64(&w, rec.comp_size);
            bw_u64(&w, rec.local_hdr_offset);
        }

        bw_bytes(&w, &rec.comment[0], (usz)rec.comment_len);
    }
    ulong cd_size = (ulong)w.pos - cd_start;

    // Optional ZIP64 EOCD Record + ZIP64 EOCD Locator
    if (need_zip64_archive) {
        ulong z64_eocd_off = (ulong)w.pos;
        bw_u32(&w, zip_types::SIG_ZIP64_EOCD);
        bw_u64(&w, 44); // size of remaining ZIP64 EOCD record
        bw_u16(&w, zip_types::VERSION_MADE_BY_UNIX);
        bw_u16(&w, zip_types::VERSION_NEEDED_ZIP64);
        bw_u32(&w, 0); // disk number
        bw_u32(&w, 0); // disk with CD
        bw_u64(&w, (ulong)count);
        bw_u64(&w, (ulong)count);
        bw_u64(&w, cd_size);
        bw_u64(&w, cd_start);

        // ZIP64 EOCD Locator (20 bytes)
        bw_u32(&w, zip_types::SIG_ZIP64_LOC);
        bw_u32(&w, 0); // disk with ZIP64 EOCD
        bw_u64(&w, z64_eocd_off);
        bw_u32(&w, 1); // total disks
    }

    // Classic EOCD (22 bytes + comment)
    bw_u32(&w, zip_types::SIG_EOCD);
    bw_u16(&w, 0);
    bw_u16(&w, 0);
    bw_u16(&w, need_zip64_archive ? 0xFFFF : (ushort)count);
    bw_u16(&w, need_zip64_archive ? 0xFFFF : (ushort)count);
    bw_u32(&w, need_zip64_archive ? 0xFFFFFFFF : (uint)cd_size);
    bw_u32(&w, need_zip64_archive ? 0xFFFFFFFF : (uint)cd_start);
    bw_u16(&w, archive_comment_len);
    bw_bytes(&w, archive_comment, (usz)archive_comment_len);

    return w.err ? 0 : w.pos;
}

fn bool parse_extra_fields(
    char* extra,
    ushort extra_len,
    ZipCdRecord* rec,
    bool has_comp_sentinel,
    bool has_uncomp_sentinel,
    bool has_off_sentinel
) {
    usz p = 0;
    while (p + 4 <= (usz)extra_len) {
        ushort tag = rd_u16(extra + p);
        ushort flen = rd_u16(extra + p + 2);
        p += 4;
        if (p + (usz)flen > (usz)extra_len) return false;
        if (tag == zip_types::EXTRA_ZIP64) {
            rec.has_zip64_extra = true;
            usz q = 0;
            if (has_uncomp_sentinel && q + 8 <= (usz)flen) {
                rec.uncomp_size = rd_u64(extra + p + q);
                q += 8;
            }
            if (has_comp_sentinel && q + 8 <= (usz)flen) {
                rec.comp_size = rd_u64(extra + p + q);
                q += 8;
            }
            if (has_off_sentinel && q + 8 <= (usz)flen) {
                rec.local_hdr_offset = rd_u64(extra + p + q);
                q += 8;
            }
        } else if (tag == zip_types::EXTRA_EXT_TIMESTAMP) {
            rec.has_ext_ts = true;
            if (flen >= 5 && (extra[p] & 1) != 0) {
                rec.mtime_unix = rd_u32(extra + p + 1);
            }
        }
        p += (usz)flen;
    }
    return p == (usz)extra_len;
}

fn bool parse_and_verify_archive(
    char* buf,
    usz len,
    ZipArchiveSummary* out_sum,
    char* scratch_decomp,
    ulong* out_digest
) {
    if (len < 22) return false;

    // 1. Scan backwards for EOCD (0x06054b50)
    usz min_eocd = len > (22 + 65535) ? len - (22 + 65535) : 0;
    usz eocd_pos = 0;
    bool found_eocd = false;
    usz scan = len - 22;
    while (true) {
        if (rd_u32(buf + scan) == zip_types::SIG_EOCD) {
            ushort clen = rd_u16(buf + scan + 20);
            if (scan + 22 + (usz)clen == len) {
                eocd_pos = scan;
                found_eocd = true;
                break;
            }
        }
        if (scan == min_eocd) break;
        scan--;
    }
    if (!found_eocd) return false;

    ushort total_16 = rd_u16(buf + eocd_pos + 10);
    uint cd_sz_32 = rd_u32(buf + eocd_pos + 12);
    uint cd_off_32 = rd_u32(buf + eocd_pos + 16);
    out_sum.comment_len = rd_u16(buf + eocd_pos + 20);
    if ((usz)out_sum.comment_len > zip_types::MAX_COMMENT) return false;
    for (usz i = 0; i < (usz)out_sum.comment_len; i++) {
        out_sum.comment[i] = buf[eocd_pos + 22 + i];
    }

    out_sum.entry_count = (ulong)total_16;
    out_sum.cd_size = (ulong)cd_sz_32;
    out_sum.cd_offset = (ulong)cd_off_32;
    out_sum.is_zip64 = false;
    out_sum.zip64_eocd_offset = 0;

    // 2. Check for ZIP64 EOCD Locator immediately before EOCD
    if (eocd_pos >= 20 && rd_u32(buf + eocd_pos - 20) == zip_types::SIG_ZIP64_LOC) {
        ulong z64_off = rd_u64(buf + eocd_pos - 20 + 8);
        if (z64_off + 56 > eocd_pos) return false;
        if (rd_u32(buf + (usz)z64_off) != zip_types::SIG_ZIP64_EOCD) return false;
        out_sum.is_zip64 = true;
        out_sum.zip64_eocd_offset = z64_off;
        out_sum.entry_count = rd_u64(buf + (usz)z64_off + 32);
        out_sum.cd_size = rd_u64(buf + (usz)z64_off + 40);
        out_sum.cd_offset = rd_u64(buf + (usz)z64_off + 48);
    }

    if (out_sum.entry_count > zip_types::MAX_ENTRIES) return false;
    if (out_sum.cd_offset + out_sum.cd_size > len) return false;

    // 3. Parse Central Directory File Headers & extract/verify every Local File Header
    usz cd_p = (usz)out_sum.cd_offset;
    usz cd_end = cd_p + (usz)out_sum.cd_size;
    ulong digest = 14695981039346656037;

    for (usz idx = 0; idx < (usz)out_sum.entry_count; idx++) {
        if (cd_p + 46 > cd_end) return false;
        if (rd_u32(buf + cd_p) != zip_types::SIG_CDFH) return false;

        ZipCdRecord* rec = &out_sum.entries[idx];
        rec.version_made_by = rd_u16(buf + cd_p + 4);
        rec.version_needed  = rd_u16(buf + cd_p + 6);
        rec.flags           = rd_u16(buf + cd_p + 8);
        rec.method          = rd_u16(buf + cd_p + 10);
        rec.mod_time        = rd_u16(buf + cd_p + 12);
        rec.mod_date        = rd_u16(buf + cd_p + 14);
        rec.crc32           = rd_u32(buf + cd_p + 16);
        uint comp32         = rd_u32(buf + cd_p + 20);
        uint uncomp32       = rd_u32(buf + cd_p + 24);
        rec.name_len        = rd_u16(buf + cd_p + 28);
        ushort extra_len    = rd_u16(buf + cd_p + 30);
        rec.comment_len     = rd_u16(buf + cd_p + 32);
        rec.disk_number_start = (uint)rd_u16(buf + cd_p + 34);
        rec.internal_attr   = rd_u16(buf + cd_p + 36);
        rec.external_attr   = rd_u32(buf + cd_p + 38);
        uint lfh_off32      = rd_u32(buf + cd_p + 42);

        rec.comp_size = (ulong)comp32;
        rec.uncomp_size = (ulong)uncomp32;
        rec.local_hdr_offset = (ulong)lfh_off32;
        rec.has_zip64_extra = false;
        rec.has_ext_ts = false;
        rec.mtime_unix = 0;

        usz var_start = cd_p + 46;
        if (var_start + (usz)rec.name_len + (usz)extra_len + (usz)rec.comment_len > cd_end) return false;
        if ((usz)rec.name_len > zip_types::MAX_NAME_LEN || (usz)rec.comment_len > zip_types::MAX_COMMENT) return false;

        for (usz k = 0; k < (usz)rec.name_len; k++) rec.name[k] = buf[var_start + k];
        if (!parse_extra_fields(
                buf + var_start + (usz)rec.name_len,
                extra_len,
                rec,
                comp32 == 0xFFFFFFFF,
                uncomp32 == 0xFFFFFFFF,
                lfh_off32 == 0xFFFFFFFF
            )) {
            return false;
        }
        usz com_start = var_start + (usz)rec.name_len + (usz)extra_len;
        for (usz k = 0; k < (usz)rec.comment_len; k++) rec.comment[k] = buf[com_start + k];
        cd_p = com_start + (usz)rec.comment_len;

        // 4. Jump to Local File Header and verify payload + CRC32
        usz lp = (usz)rec.local_hdr_offset;
        if (lp + 30 > len) return false;
        if (rd_u32(buf + lp) != zip_types::SIG_LFH) return false;
        ushort lfh_flags = rd_u16(buf + lp + 6);
        ushort lfh_method = rd_u16(buf + lp + 8);
        ushort lfh_name_len = rd_u16(buf + lp + 26);
        ushort lfh_extra_len = rd_u16(buf + lp + 28);
        if (lfh_method != rec.method || lfh_name_len != rec.name_len) return false;
        usz data_pos = lp + 30 + (usz)lfh_name_len + (usz)lfh_extra_len;
        if (data_pos + (usz)rec.comp_size > len) return false;

        // Check Data Descriptor if FLAG_DATA_DESC is set
        if ((lfh_flags & zip_types::FLAG_DATA_DESC) != 0) {
            usz dd = data_pos + (usz)rec.comp_size;
            if (dd + 4 > len || rd_u32(buf + dd) != zip_types::SIG_DDESC) return false;
            if (rd_u32(buf + dd + 4) != rec.crc32) return false;
        }

        // Extract and CRC-check payload
        char* plain_ptr = buf + data_pos;
        if (rec.method == zip_types::METHOD_DEFLATE) {
            if (rec.uncomp_size > zip_types::MAX_SCRATCH) return false;
            usz out_n = zip_types::tinfl_decompress_mem_to_mem(
                scratch_decomp,
                zip_types::MAX_SCRATCH,
                buf + data_pos,
                (usz)rec.comp_size,
                zip_types::TINFL_FLAG_USING_NON_WRAPPING_OUTPUT_BUF
            );
            if ((ulong)out_n != rec.uncomp_size) return false;
            plain_ptr = scratch_decomp;
        } else if (rec.method != zip_types::METHOD_STORE) {
            return false;
        }

        uint actual_crc = zip_types::mz_crc32(0, plain_ptr, (usz)rec.uncomp_size);
        if (actual_crc != rec.crc32) return false;

        DosDateTime dt_check;
        dt_check.dos_time = rec.mod_time;
        dt_check.dos_date = rec.mod_date;
        digest ^= (ulong)actual_crc | ((ulong)zip_types::verify_dos_roundtrip(dt_check) << 32);
        digest *= 1099511628211;
        digest ^= rec.comp_size ^ (rec.uncomp_size << 17) ^ rec.local_hdr_offset;
        digest *= 1099511628211;
    }

    if (cd_p != cd_end) return false;
    *out_digest = digest;
    return true;
}
