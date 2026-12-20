const std = @import("std");
const macho = std.macho;

pub const ArchSpec = struct {
    cputype: macho.cpu_type_t,
    cpusubtype: macho.cpu_subtype_t,
    page_align: u64,
    page_shift: u32,
    code_words: usize,
    seed: u64,
};

fn pad16Name(src: []const u8) [16]u8 {
    var out = std.mem.zeroes([16]u8);
    const n = @min(src.len, 16);
    @memcpy(out[0..n], src[0..n]);
    return out;
}

inline fn alignUp(val: u64, align_val: u64) u64 {
    return (val + align_val - 1) & ~(align_val - 1);
}

fn splitmix(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

const PatchSlot = struct {
    file_off_pos: usize,
    value_offset: u64,
};

pub const MachOBuildResult = struct {
    image: []u8,
    ncmds: u32,
    nsyms: u32,
    strtab_size: u32,
    codesig_pages: u32,
};

pub fn buildSingleArchMachO(alloc: std.mem.Allocator, spec: ArchSpec) !MachOBuildResult {
    var rng = spec.seed;

    // Synthesize __text machine code, __cstring literals, __const data, and __data initialized globals
    const text_len: usize = spec.code_words * 4;
    const cstring_bytes = "_glorp_entry\x00/usr/lib/libSystem.B.dylib\x00macho_v3_mem64\x00LC_SEGMENT_64\x00";
    const const_len: usize = 256;
    const data_len: usize = 512;
    const bss_len: usize = 1024;

    // Build 96 symbols (32 local, 48 extdef, 16 undef) + string table
    const n_local: u32 = 32;
    const n_extdef: u32 = 48;
    const n_undef: u32 = 16;
    const total_syms: u32 = n_local + n_extdef + n_undef;

    var strtab = std.ArrayList(u8).empty;
    try strtab.append(alloc, 0); // Mach-O string table starts with NUL byte

    var syms = try alloc.alloc(macho.nlist_64, total_syms);
    for (0..total_syms) |i| {
        const strx: u32 = @intCast(strtab.items.len);
        var name_buf: [32]u8 = undefined;
        const prefix = if (i < n_local) "L_blk_" else if (i < n_local + n_extdef) "_sym_" else "_ext_";
        const name = std.fmt.bufPrint(&name_buf, "{s}{d:0>3}", .{ prefix, i }) catch "_s";
        try strtab.appendSlice(alloc, name);
        try strtab.append(alloc, 0);

        if (i < n_local) {
            syms[i] = .{
                .n_strx = strx,
                .n_type = .{ .bits = .{ .ext = false, .type = .sect, .pext = false, .is_stab = 0 } },
                .n_sect = 1,
                .n_desc = @bitCast(@as(u16, 0)),
                .n_value = 0x100000000 + 0x1000 + @as(u64, @intCast(i * 16)),
            };
        } else if (i < n_local + n_extdef) {
            const is_data = (i % 3 == 0);
            syms[i] = .{
                .n_strx = strx,
                .n_type = .{ .bits = .{ .ext = true, .type = .sect, .pext = false, .is_stab = 0 } },
                .n_sect = if (is_data) 4 else 1,
                .n_desc = @bitCast(@as(u16, 0)),
                .n_value = if (is_data)
                    0x100010000 + @as(u64, @intCast((i - n_local) * 8))
                else
                    0x100000000 + 0x1000 + @as(u64, @intCast((i - n_local) * 24)),
            };
        } else {
            syms[i] = .{
                .n_strx = strx,
                .n_type = .{ .bits = .{ .ext = true, .type = .undf, .pext = false, .is_stab = 0 } },
                .n_sect = 0,
                .n_desc = @bitCast(@as(u16, 0x0100)),
                .n_value = 0,
            };
        }
    }
    while ((strtab.items.len & 7) != 0) {
        try strtab.append(alloc, 0);
    }

    // Load command layout offsets
    const hdr_size: u64 = @sizeOf(macho.mach_header_64);
    const seg_size: u64 = @sizeOf(macho.segment_command_64);
    const sect_size: u64 = @sizeOf(macho.section_64);
    const symtab_size: u64 = @sizeOf(macho.symtab_command);
    const dysym_size: u64 = @sizeOf(macho.dysymtab_command);
    const uuid_size: u64 = @sizeOf(macho.uuid_command);
    const build_ver_size: u64 = @sizeOf(macho.build_version_command) + @sizeOf(macho.build_tool_version);
    const main_size: u64 = @sizeOf(macho.entry_point_command);
    const linkedit_data_size: u64 = @sizeOf(macho.linkedit_data_command);

    const text_cmdsize: u32 = @intCast(seg_size + 3 * sect_size);
    const data_cmdsize: u32 = @intCast(seg_size + 2 * sect_size);
    const sizeofcmds: u32 = @intCast(
        seg_size + // __PAGEZERO
            text_cmdsize + // __TEXT (3 sections)
            data_cmdsize + // __DATA (2 sections)
            seg_size + // __LINKEDIT
            symtab_size +
            dysym_size +
            uuid_size +
            build_ver_size +
            main_size +
            linkedit_data_size, // LC_CODE_SIGNATURE
    );
    const ncmds: u32 = 10;

    // Memory64 offset calculations
    const text_sec_off: u64 = alignUp(hdr_size + sizeofcmds, 16);
    const cstr_sec_off: u64 = alignUp(text_sec_off + text_len, 4);
    const const_sec_off: u64 = alignUp(cstr_sec_off + cstring_bytes.len, 16);
    const text_seg_filesize: u64 = alignUp(const_sec_off + const_len, spec.page_align);
    const text_vmaddr: u64 = 0x100000000;

    const data_fileoff: u64 = text_seg_filesize;
    const data_vmaddr: u64 = text_vmaddr + text_seg_filesize;
    const data_sec_off: u64 = data_fileoff;
    const bss_vmaddr: u64 = data_vmaddr + alignUp(data_len, 16);
    const data_seg_filesize: u64 = alignUp(data_len, spec.page_align);
    const data_seg_vmsize: u64 = alignUp(alignUp(data_len, 16) + bss_len, spec.page_align);

    const linkedit_fileoff: u64 = data_fileoff + data_seg_filesize;
    const linkedit_vmaddr: u64 = data_vmaddr + data_seg_vmsize;
    const symoff: u64 = linkedit_fileoff;
    const sym_bytes_len: u64 = @as(u64, total_syms) * @sizeOf(macho.nlist_64);
    const stroff: u64 = symoff + sym_bytes_len;
    const strsize: u64 = strtab.items.len;

    const codesig_off: u64 = alignUp(stroff + strsize, 16);
    const code_pages: u32 = @intCast((codesig_off + 4095) / 4096);
    // Code signature blob: 16-byte header + N * 32-byte SHA-256 page digests
    const codesig_size: u64 = alignUp(16 + @as(u64, code_pages) * 32, 16);
    const linkedit_filesize: u64 = (codesig_off - linkedit_fileoff) + codesig_size;
    const linkedit_vmsize: u64 = alignUp(linkedit_filesize, spec.page_align);
    const total_file_size: usize = @intCast(linkedit_fileoff + linkedit_filesize);

    var buf = try alloc.alloc(u8, total_file_size);
    @memset(buf, 0);

    var cursor: usize = 0;
    const writeStruct = struct {
        fn put(dst: []u8, pos: *usize, val: anytype) void {
            const bytes = std.mem.asBytes(&val);
            @memcpy(dst[pos.* .. pos.* + bytes.len], bytes);
            pos.* += bytes.len;
        }
    }.put;

    // 1. mach_header_64
    writeStruct(buf, &cursor, macho.mach_header_64{
        .magic = macho.MH_MAGIC_64,
        .cputype = spec.cputype,
        .cpusubtype = spec.cpusubtype,
        .filetype = macho.MH_EXECUTE,
        .ncmds = ncmds,
        .sizeofcmds = sizeofcmds,
        .flags = macho.MH_NOUNDEFS | macho.MH_DYLDLINK | macho.MH_TWOLEVEL | 0x00200000, // MH_PIE
        .reserved = 0,
    });

    // 2. __PAGEZERO
    writeStruct(buf, &cursor, macho.segment_command_64{
        .cmdsize = @intCast(seg_size),
        .segname = pad16Name("__PAGEZERO"),
        .vmaddr = 0,
        .vmsize = text_vmaddr,
        .fileoff = 0,
        .filesize = 0,
        .maxprot = .{},
        .initprot = .{},
        .nsects = 0,
        .flags = 0,
    });

    // 3. __TEXT + 3 sections
    writeStruct(buf, &cursor, macho.segment_command_64{
        .cmdsize = text_cmdsize,
        .segname = pad16Name("__TEXT"),
        .vmaddr = text_vmaddr,
        .vmsize = text_seg_filesize,
        .fileoff = 0,
        .filesize = text_seg_filesize,
        .maxprot = .{ .READ = true, .EXEC = true },
        .initprot = .{ .READ = true, .EXEC = true },
        .nsects = 3,
        .flags = 0,
    });
    writeStruct(buf, &cursor, macho.section_64{
        .sectname = pad16Name("__text"),
        .segname = pad16Name("__TEXT"),
        .addr = text_vmaddr + text_sec_off,
        .size = text_len,
        .offset = @intCast(text_sec_off),
        .@"align" = 4,
        .flags = 0x80000400, // S_REGULAR | S_ATTR_PURE_INSTRUCTIONS | S_ATTR_SOME_INSTRUCTIONS
    });
    writeStruct(buf, &cursor, macho.section_64{
        .sectname = pad16Name("__cstring"),
        .segname = pad16Name("__TEXT"),
        .addr = text_vmaddr + cstr_sec_off,
        .size = cstring_bytes.len,
        .offset = @intCast(cstr_sec_off),
        .@"align" = 2,
        .flags = 0x2, // S_CSTRING_LITERALS
    });
    writeStruct(buf, &cursor, macho.section_64{
        .sectname = pad16Name("__const"),
        .segname = pad16Name("__TEXT"),
        .addr = text_vmaddr + const_sec_off,
        .size = const_len,
        .offset = @intCast(const_sec_off),
        .@"align" = 4,
        .flags = 0x0,
    });

    // 4. __DATA + 2 sections
    writeStruct(buf, &cursor, macho.segment_command_64{
        .cmdsize = data_cmdsize,
        .segname = pad16Name("__DATA"),
        .vmaddr = data_vmaddr,
        .vmsize = data_seg_vmsize,
        .fileoff = data_fileoff,
        .filesize = data_seg_filesize,
        .maxprot = .{ .READ = true, .WRITE = true },
        .initprot = .{ .READ = true, .WRITE = true },
        .nsects = 2,
        .flags = 0,
    });
    writeStruct(buf, &cursor, macho.section_64{
        .sectname = pad16Name("__data"),
        .segname = pad16Name("__DATA"),
        .addr = data_vmaddr,
        .size = data_len,
        .offset = @intCast(data_sec_off),
        .@"align" = 4,
        .flags = 0x0,
    });
    writeStruct(buf, &cursor, macho.section_64{
        .sectname = pad16Name("__bss"),
        .segname = pad16Name("__DATA"),
        .addr = bss_vmaddr,
        .size = bss_len,
        .offset = 0,
        .@"align" = 4,
        .flags = 0x1, // S_ZEROFILL
    });

    // 5. __LINKEDIT
    writeStruct(buf, &cursor, macho.segment_command_64{
        .cmdsize = @intCast(seg_size),
        .segname = pad16Name("__LINKEDIT"),
        .vmaddr = linkedit_vmaddr,
        .vmsize = linkedit_vmsize,
        .fileoff = linkedit_fileoff,
        .filesize = linkedit_filesize,
        .maxprot = .{ .READ = true },
        .initprot = .{ .READ = true },
        .nsects = 0,
        .flags = 0,
    });

    // 6. LC_SYMTAB
    writeStruct(buf, &cursor, macho.symtab_command{
        .symoff = @intCast(symoff),
        .nsyms = total_syms,
        .stroff = @intCast(stroff),
        .strsize = @intCast(strsize),
    });

    // 7. LC_DYSYMTAB
    writeStruct(buf, &cursor, macho.dysymtab_command{
        .ilocalsym = 0,
        .nlocalsym = n_local,
        .iextdefsym = n_local,
        .nextdefsym = n_extdef,
        .iundefsym = n_local + n_extdef,
        .nundefsym = n_undef,
    });

    // 8. LC_UUID (filled deterministically)
    var uuid_cmd = macho.uuid_command{};
    for (0..2) |k| {
        const v = splitmix(&rng);
        std.mem.writeInt(u64, uuid_cmd.uuid[k * 8 ..][0..8], v, .little);
    }
    uuid_cmd.uuid[6] = (uuid_cmd.uuid[6] & 0x0f) | 0x40;
    uuid_cmd.uuid[8] = (uuid_cmd.uuid[8] & 0x3f) | 0x80;
    writeStruct(buf, &cursor, uuid_cmd);

    // 9. LC_BUILD_VERSION + build_tool_version
    writeStruct(buf, &cursor, macho.build_version_command{
        .cmdsize = @intCast(build_ver_size),
        .platform = .MACOS,
        .minos = 0x000e0000, // 14.0.0
        .sdk = 0x000f0000, // 15.0.0
        .ntools = 1,
    });
    writeStruct(buf, &cursor, macho.build_tool_version{
        .tool = .LD,
        .version = 0x045f0000,
    });

    // 10. LC_MAIN
    writeStruct(buf, &cursor, macho.entry_point_command{
        .entryoff = text_sec_off,
        .stacksize = 1048576,
    });

    // 11. LC_CODE_SIGNATURE
    writeStruct(buf, &cursor, macho.linkedit_data_command{
        .cmd = .CODE_SIGNATURE,
        .dataoff = @intCast(codesig_off),
        .datasize = @intCast(codesig_size),
    });

    // Fill section payloads
    var tpos: usize = @intCast(text_sec_off);
    for (0..spec.code_words) |_| {
        const insn: u32 = @truncate(splitmix(&rng));
        std.mem.writeInt(u32, buf[tpos .. tpos + 4][0..4], insn, .little);
        tpos += 4;
    }
    const cstr_off_sz: usize = @intCast(cstr_sec_off);
    @memcpy(buf[cstr_off_sz .. cstr_off_sz + cstring_bytes.len], cstring_bytes);
    const const_off_sz: usize = @intCast(const_sec_off);
    for (0..const_len) |i| {
        buf[const_off_sz + i] = @truncate(splitmix(&rng));
    }
    const data_off_sz: usize = @intCast(data_sec_off);
    for (0..data_len) |i| {
        buf[data_off_sz + i] = @truncate(splitmix(&rng));
    }

    // Write nlist_64 table & string table in __LINKEDIT
    const sym_bytes = std.mem.sliceAsBytes(syms);
    const symoff_sz: usize = @intCast(symoff);
    const stroff_sz: usize = @intCast(stroff);
    @memcpy(buf[symoff_sz .. symoff_sz + sym_bytes.len], sym_bytes);
    @memcpy(buf[stroff_sz .. stroff_sz + strtab.items.len], strtab.items);

    // Write CodeDirectory page SHA-256 hashes at codesig_off
    const cs_base: usize = @intCast(codesig_off);
    std.mem.writeInt(u32, buf[cs_base .. cs_base + 4][0..4], 0xfade0c02, .big); // CSMAGIC_CODEDIRECTORY
    std.mem.writeInt(u32, buf[cs_base + 4 .. cs_base + 8][0..4], @intCast(codesig_size), .big);
    std.mem.writeInt(u32, buf[cs_base + 8 .. cs_base + 12][0..4], 4096, .big); // page size
    std.mem.writeInt(u32, buf[cs_base + 12 .. cs_base + 16][0..4], code_pages, .big);

    for (0..code_pages) |p| {
        const start = p * 4096;
        const end = @min(start + 4096, @as(usize, @intCast(codesig_off)));
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(buf[start..end], &digest, .{});
        const slot = cs_base + 16 + p * 32;
        @memcpy(buf[slot .. slot + 32], &digest);
    }

    return .{
        .image = buf,
        .ncmds = ncmds,
        .nsyms = total_syms,
        .strtab_size = @intCast(strsize),
        .codesig_pages = code_pages,
    };
}

pub fn buildUniversalFatBinary(
    alloc: std.mem.Allocator,
    slices: []const MachOBuildResult,
    specs: []const ArchSpec,
) ![]u8 {
    const hdr_bytes = @sizeOf(macho.fat_header) + slices.len * @sizeOf(macho.fat_arch);
    var offset: u64 = alignUp(hdr_bytes, 16384);
    var offsets = try alloc.alloc(u64, slices.len);
    for (slices, 0..) |sl, i| {
        offsets[i] = offset;
        offset = alignUp(offset + sl.image.len, 16384);
    }

    var fat = try alloc.alloc(u8, @intCast(offset));
    @memset(fat, 0);

    // Big-endian fat_header
    std.mem.writeInt(u32, fat[0..4], 0xcafebabe, .big); // FAT_MAGIC
    std.mem.writeInt(u32, fat[4..8], @intCast(slices.len), .big);

    var pos: usize = 8;
    for (slices, 0..) |sl, i| {
        std.mem.writeInt(i32, fat[pos .. pos + 4][0..4], specs[i].cputype, .big);
        std.mem.writeInt(i32, fat[pos + 4 .. pos + 8][0..4], specs[i].cpusubtype, .big);
        std.mem.writeInt(u32, fat[pos + 8 .. pos + 12][0..4], @intCast(offsets[i]), .big);
        std.mem.writeInt(u32, fat[pos + 12 .. pos + 16][0..4], @intCast(sl.image.len), .big);
        std.mem.writeInt(u32, fat[pos + 16 .. pos + 20][0..4], specs[i].page_shift, .big);
        pos += 20;

        const dst_off: usize = @intCast(offsets[i]);
        @memcpy(fat[dst_off .. dst_off + sl.image.len], sl.image);
    }

    return fat;
}
