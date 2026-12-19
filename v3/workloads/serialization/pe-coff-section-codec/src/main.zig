const std = @import("std");
const pe = @import("pe_format.zig");

extern "env" fn pe_guard_validate_headers(ptr: u64, len: u64) i32;
extern "env" fn pe_guard_rva_to_offset(sec_ptr: u64, num_sec: i32, rva: u32) i32;

var heap_buf: [64 * 1024]u8 = undefined;

fn fnvMix(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

fn fnvBytes(h0: u64, data: []const u8) u64 {
    var h = h0;
    for (data) |b| {
        h = (h ^ b) *% 1099511628211;
    }
    return h;
}

fn readCString(buf: []const u8, off: usize) []const u8 {
    var end = off;
    while (end < buf.len and buf[end] != 0) : (end += 1) {}
    return buf[off..end];
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&heap_buf);
    const alloc = fba.allocator();

    const img = pe.buildSyntheticPe64(alloc) catch return 0xDEAD0001;
    const img_ptr: u64 = @intFromPtr(img.ptr);
    const num_sec = pe_guard_validate_headers(img_ptr, @intCast(img.len));
    if (num_sec != 5) return 0xDEAD0002;

    const lfanew: usize = pe.readU32(img, 60);
    const coff = lfanew + 4;
    const opt = coff + 20;
    const opt_size: usize = pe.readU16(img, coff + 16);
    const sec_off = opt + opt_size;
    const sec_ptr: u64 = @intFromPtr(img.ptr + sec_off);

    var acc: u64 = 14695981039346656037;

    // 1. Verify PE header checksum
    const stored_csum = pe.readU32(img, opt + 64);
    const calc_csum = pe.computePeChecksum(img, opt + 64);
    if (stored_csum != calc_csum) return 0xDEAD0003;
    acc = fnvMix(acc, stored_csum);

    // 2. Test Wasm exception catching on corrupted header & unmapped RVA
    var corrupt_hdr: [512]u8 = undefined;
    @memcpy(&corrupt_hdr, img[0..512]);
    corrupt_hdr[0] = 'X'; // break MZ signature
    const bad_res = pe_guard_validate_headers(@intFromPtr(&corrupt_hdr), corrupt_hdr.len);
    if (bad_res >= 0) return 0xDEAD0004;
    acc = fnvMix(acc, @as(u32, @bitCast(bad_res)));

    const bad_rva_res = pe_guard_rva_to_offset(sec_ptr, num_sec, 0x99990000);
    if (bad_rva_res >= 0) return 0xDEAD0005;
    acc = fnvMix(acc, @as(u32, @bitCast(bad_rva_res)));

    // 3. Parse .idata (Import Directory Table + ILT + Hint/Name)
    const dd = opt + 112;
    const idata_rva = pe.readU32(img, dd + pe.DIR_IMPORT * 8);
    const imp_off_i = pe_guard_rva_to_offset(sec_ptr, num_sec, idata_rva);
    if (imp_off_i < 0) return 0xDEAD0006;
    var imp_off: usize = @intCast(imp_off_i);

    while (imp_off + 20 <= img.len) : (imp_off += 20) {
        const ilt_rva = pe.readU32(img, imp_off);
        const name_rva = pe.readU32(img, imp_off + 12);
        const iat_rva = pe.readU32(img, imp_off + 16);
        if (ilt_rva == 0 and name_rva == 0) break;

        const dll_off_i = pe_guard_rva_to_offset(sec_ptr, num_sec, name_rva);
        const ilt_off_i = pe_guard_rva_to_offset(sec_ptr, num_sec, ilt_rva);
        const iat_off_i = pe_guard_rva_to_offset(sec_ptr, num_sec, iat_rva);
        if (dll_off_i < 0 or ilt_off_i < 0 or iat_off_i < 0) return 0xDEAD0007;

        const dll_name = readCString(img, @intCast(dll_off_i));
        acc = fnvBytes(acc, dll_name);

        var entry_idx: usize = 0;
        while (true) : (entry_idx += 1) {
            const ilt_val = pe.readU64(img, @as(usize, @intCast(ilt_off_i)) + entry_idx * 8);
            const iat_val = pe.readU64(img, @as(usize, @intCast(iat_off_i)) + entry_idx * 8);
            if (ilt_val == 0) break;
            acc = fnvMix(acc, ilt_val ^ iat_val);
            const ibn_off_i = pe_guard_rva_to_offset(sec_ptr, num_sec, @truncate(ilt_val));
            if (ibn_off_i < 0) return 0xDEAD0008;
            const ibn_off: usize = @intCast(ibn_off_i);
            const hint = pe.readU16(img, ibn_off);
            const fn_name = readCString(img, ibn_off + 2);
            acc = fnvMix(acc, hint);
            acc = fnvBytes(acc, fn_name);
        }
    }

    // 4. Parse .edata (Export Directory + binary search by name)
    const edata_rva = pe.readU32(img, dd + pe.DIR_EXPORT * 8);
    const edata_off_i = pe_guard_rva_to_offset(sec_ptr, num_sec, edata_rva);
    if (edata_off_i < 0) return 0xDEAD0009;
    const edata_off: usize = @intCast(edata_off_i);

    const num_names = pe.readU32(img, edata_off + 24);
    const fn_tbl_off: usize = @intCast(pe_guard_rva_to_offset(sec_ptr, num_sec, pe.readU32(img, edata_off + 28)));
    const nm_tbl_off: usize = @intCast(pe_guard_rva_to_offset(sec_ptr, num_sec, pe.readU32(img, edata_off + 32)));
    const ord_tbl_off: usize = @intCast(pe_guard_rva_to_offset(sec_ptr, num_sec, pe.readU32(img, edata_off + 36)));

    var ei: usize = 0;
    while (ei < num_names) : (ei += 1) {
        const sym_name_rva = pe.readU32(img, nm_tbl_off + ei * 4);
        const sym_name_off: usize = @intCast(pe_guard_rva_to_offset(sec_ptr, num_sec, sym_name_rva));
        const ord = pe.readU16(img, ord_tbl_off + ei * 2);
        const fn_rva = pe.readU32(img, fn_tbl_off + @as(usize, ord) * 4);
        acc = fnvBytes(acc, readCString(img, sym_name_off));
        acc = fnvMix(acc, (@as(u64, ord) << 32) | fn_rva);
    }

    // 5. Parse & apply .reloc base-relocation blocks with delta = +0x20000000
    const reloc_rva = pe.readU32(img, dd + pe.DIR_BASERELOC * 8);
    const reloc_size = pe.readU32(img, dd + pe.DIR_BASERELOC * 8 + 4);
    const reloc_base_off: usize = @intCast(pe_guard_rva_to_offset(sec_ptr, num_sec, reloc_rva));
    const reloc_delta: u64 = 0x20000000;

    var rpos: usize = 0;
    while (rpos + 8 <= reloc_size) {
        const page_rva = pe.readU32(img, reloc_base_off + rpos);
        const blk_size = pe.readU32(img, reloc_base_off + rpos + 4);
        if (blk_size < 8 or rpos + blk_size > reloc_size) break;
        const n_entries = (blk_size - 8) / 2;
        var k: usize = 0;
        while (k < n_entries) : (k += 1) {
            const entry = pe.readU16(img, reloc_base_off + rpos + 8 + k * 2);
            const rtype = entry >> 12;
            const roff: u32 = entry & 0x0FFF;
            if (rtype == pe.IMAGE_REL_BASED_DIR64) {
                const target_off_i = pe_guard_rva_to_offset(sec_ptr, num_sec, page_rva + roff);
                if (target_off_i < 0) return 0xDEAD000A;
                const target_off: usize = @intCast(target_off_i);
                const orig_va = pe.readU64(img, target_off);
                const patched_va = orig_va +% reloc_delta;
                pe.writeU64(img, target_off, patched_va);
                acc = fnvMix(acc, patched_va);
            }
        }
        rpos += blk_size;
    }

    // 6. Compute final SHA-256 and CRC32 over relocated PE32+ image
    var sha_out: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(img, &sha_out, .{});
    const crc = std.hash.Crc32.hash(img);

    acc = fnvBytes(acc, &sha_out);
    acc = fnvMix(acc, crc);
    return acc;
}
