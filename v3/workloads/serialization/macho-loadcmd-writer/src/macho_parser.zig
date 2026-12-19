const std = @import("std");
const macho = std.macho;

inline fn fnvMix(h: u64, v: u64) u64 {
    return (h ^ v) *% 0x100000001b3;
}

const CmdWalkState = struct {
    image: []const u8,
    cursor: usize,
    remaining_cmds: u32,
    seg_count: u32,
    sect_count: u32,
    symoff: u32,
    nsyms: u32,
    stroff: u32,
    strsize: u32,
    codesig_off: u32,
    codesig_size: u32,
    entryoff: u64,
    digest: u64,
    last_cmdsize: u32,
    ok: bool,
};

// Zero-stack Wasm 3.0 mutual tail-call recursive load-command walker (`return_call`)
noinline fn walkLoadCommandsAdvance(st: *CmdWalkState) u64 {
    st.cursor += st.last_cmdsize;
    st.remaining_cmds -= 1;
    return @call(.always_tail, walkLoadCommandsTail, .{st});
}

noinline fn walkLoadCommandsTail(st: *CmdWalkState) u64 {
    if (!st.ok or st.remaining_cmds == 0) {
        return st.digest;
    }
    if (st.cursor + @sizeOf(macho.load_command) > st.image.len) {
        st.ok = false;
        return 0;
    }

    const lc = std.mem.bytesAsValue(macho.load_command, st.image[st.cursor..][0..@sizeOf(macho.load_command)]);
    if (lc.cmdsize < 8 or st.cursor + lc.cmdsize > st.image.len) {
        st.ok = false;
        return 0;
    }

    st.digest = fnvMix(st.digest, @intFromEnum(lc.cmd));
    st.digest = fnvMix(st.digest, lc.cmdsize);

    switch (lc.cmd) {
        .SEGMENT_64 => {
            const seg = std.mem.bytesAsValue(
                macho.segment_command_64,
                st.image[st.cursor..][0..@sizeOf(macho.segment_command_64)],
            );
            st.seg_count += 1;
            st.digest = fnvMix(st.digest, seg.vmaddr);
            st.digest = fnvMix(st.digest, seg.vmsize);
            st.digest = fnvMix(st.digest, seg.fileoff);
            st.digest = fnvMix(st.digest, seg.filesize);

            if (seg.fileoff + seg.filesize > st.image.len) {
                st.ok = false;
                return 0;
            }
            var sec_pos = st.cursor + @sizeOf(macho.segment_command_64);
            for (0..seg.nsects) |_| {
                const sec = std.mem.bytesAsValue(
                    macho.section_64,
                    st.image[sec_pos..][0..@sizeOf(macho.section_64)],
                );
                st.sect_count += 1;
                st.digest = fnvMix(st.digest, sec.addr);
                st.digest = fnvMix(st.digest, sec.size);
                st.digest = fnvMix(st.digest, sec.offset);
                sec_pos += @sizeOf(macho.section_64);
            }
        },
        .SYMTAB => {
            const sym = std.mem.bytesAsValue(
                macho.symtab_command,
                st.image[st.cursor..][0..@sizeOf(macho.symtab_command)],
            );
            st.symoff = sym.symoff;
            st.nsyms = sym.nsyms;
            st.stroff = sym.stroff;
            st.strsize = sym.strsize;
        },
        .MAIN => {
            const main_cmd = std.mem.bytesAsValue(
                macho.entry_point_command,
                st.image[st.cursor..][0..@sizeOf(macho.entry_point_command)],
            );
            st.entryoff = main_cmd.entryoff;
            st.digest = fnvMix(st.digest, main_cmd.entryoff);
        },
        .CODE_SIGNATURE => {
            const cs = std.mem.bytesAsValue(
                macho.linkedit_data_command,
                st.image[st.cursor..][0..@sizeOf(macho.linkedit_data_command)],
            );
            st.codesig_off = cs.dataoff;
            st.codesig_size = cs.datasize;
        },
        else => {},
    }

    st.last_cmdsize = lc.cmdsize;
    return @call(.always_tail, walkLoadCommandsAdvance, .{st});
}

const SymWalkState = struct {
    image: []const u8,
    symoff: usize,
    stroff: usize,
    strsize: usize,
    idx: u32,
    nsyms: u32,
    ext_count: u32,
    undef_count: u32,
    digest: u64,
};

// Zero-stack Wasm 3.0 tail-call recursive LC_SYMTAB nlist_64 verifier (`return_call`)
noinline fn walkSymtabTail(st: *SymWalkState) u64 {
    if (st.idx >= st.nsyms) {
        return st.digest;
    }
    const off = st.symoff + @as(usize, st.idx) * @sizeOf(macho.nlist_64);
    const nl = std.mem.bytesAsValue(macho.nlist_64, st.image[off..][0..@sizeOf(macho.nlist_64)]);

    if (nl.n_type.bits.ext) st.ext_count += 1;
    if (nl.n_type.bits.type == .undf) st.undef_count += 1;

    var name_hash: u64 = 0xcbf29ce484222325;
    if (nl.n_strx < st.strsize) {
        var p = st.stroff + nl.n_strx;
        const end = st.stroff + st.strsize;
        while (p < end and st.image[p] != 0) : (p += 1) {
            name_hash = fnvMix(name_hash, st.image[p]);
        }
    }
    st.digest = fnvMix(st.digest, name_hash);
    st.digest = fnvMix(st.digest, nl.n_value);

    st.idx += 1;
    return @call(.always_tail, walkSymtabTail, .{st});
}

pub fn verifySingleArchMachO(image: []const u8) u64 {
    if (image.len < @sizeOf(macho.mach_header_64)) return 0;
    const hdr = std.mem.bytesAsValue(macho.mach_header_64, image[0..@sizeOf(macho.mach_header_64)]);
    if (hdr.magic != macho.MH_MAGIC_64) return 0;

    var cmd_st = CmdWalkState{
        .image = image,
        .cursor = @sizeOf(macho.mach_header_64),
        .remaining_cmds = hdr.ncmds,
        .seg_count = 0,
        .sect_count = 0,
        .symoff = 0,
        .nsyms = 0,
        .stroff = 0,
        .strsize = 0,
        .codesig_off = 0,
        .codesig_size = 0,
        .entryoff = 0,
        .digest = 0xcbf29ce484222325,
        .last_cmdsize = 0,
        .ok = true,
    };
    const cmd_digest = walkLoadCommandsTail(&cmd_st);
    if (!cmd_st.ok or cmd_st.seg_count != 4 or cmd_st.sect_count != 5) return 0;

    var sym_st = SymWalkState{
        .image = image,
        .symoff = cmd_st.symoff,
        .stroff = cmd_st.stroff,
        .strsize = cmd_st.strsize,
        .idx = 0,
        .nsyms = cmd_st.nsyms,
        .ext_count = 0,
        .undef_count = 0,
        .digest = cmd_digest,
    };
    var digest = walkSymtabTail(&sym_st);
    digest = fnvMix(digest, sym_st.ext_count);
    digest = fnvMix(digest, sym_st.undef_count);

    // Verify CodeDirectory SHA-256 page hashes
    if (cmd_st.codesig_off == 0 or cmd_st.codesig_off + 16 > image.len) return 0;
    const cs = image[cmd_st.codesig_off..];
    const cs_magic = std.mem.readInt(u32, cs[0..4], .big);
    const pages = std.mem.readInt(u32, cs[12..16], .big);
    if (cs_magic != 0xfade0c02) return 0;

    for (0..pages) |p| {
        const start = p * 4096;
        const end = @min(start + 4096, @as(usize, cmd_st.codesig_off));
        var page_sha: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(image[start..end], &page_sha, .{});
        const expected = cs[16 + p * 32 ..][0..32];
        if (!std.mem.eql(u8, &page_sha, expected)) return 0;
        digest = fnvMix(digest, std.mem.readInt(u64, page_sha[0..8], .little));
    }

    return digest;
}

pub fn verifyUniversalFatBinary(fat: []const u8) u64 {
    if (fat.len < 8) return 0;
    const magic = std.mem.readInt(u32, fat[0..4], .big);
    if (magic != 0xcafebabe) return 0;
    const nfat = std.mem.readInt(u32, fat[4..8], .big);

    var digest: u64 = 0xcbf29ce484222325;
    digest = fnvMix(digest, nfat);
    digest = fnvMix(digest, fat.len);

    var pos: usize = 8;
    for (0..nfat) |_| {
        const cputype = std.mem.readInt(i32, fat[pos .. pos + 4][0..4], .big);
        const offset = std.mem.readInt(u32, fat[pos + 8 .. pos + 12][0..4], .big);
        const size = std.mem.readInt(u32, fat[pos + 12 .. pos + 16][0..4], .big);
        pos += 20;

        if (@as(usize, offset) + @as(usize, size) > fat.len) return 0;
        const slice_hash = verifySingleArchMachO(fat[offset .. offset + size]);
        if (slice_hash == 0) return 0;
        digest = fnvMix(digest, @as(u64, @bitCast(@as(i64, cputype))));
        digest = fnvMix(digest, slice_hash);
    }
    return digest;
}
