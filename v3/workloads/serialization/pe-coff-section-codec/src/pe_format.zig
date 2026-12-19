const std = @import("std");

pub const IMAGE_DOS_SIGNATURE: u16 = 0x5A4D;
pub const IMAGE_NT_SIGNATURE: u32 = 0x00004550;
pub const IMAGE_FILE_MACHINE_AMD64: u16 = 0x8664;
pub const IMAGE_NT_OPTIONAL_HDR64_MAGIC: u16 = 0x020B;

pub const DIR_EXPORT: usize = 0;
pub const DIR_IMPORT: usize = 1;
pub const DIR_BASERELOC: usize = 5;
pub const DIR_IAT: usize = 12;

pub const IMAGE_REL_BASED_DIR64: u16 = 10;

pub const SectionSpec = struct {
    name: [8]u8,
    virtual_address: u32,
    virtual_size: u32,
    raw_ptr: u32,
    raw_size: u32,
    characteristics: u32,
};

pub inline fn writeU16(buf: []u8, off: usize, v: u16) void {
    std.mem.writeInt(u16, buf[off..][0..2], v, .little);
}

pub inline fn writeU32(buf: []u8, off: usize, v: u32) void {
    std.mem.writeInt(u32, buf[off..][0..4], v, .little);
}

pub inline fn writeU64(buf: []u8, off: usize, v: u64) void {
    std.mem.writeInt(u64, buf[off..][0..8], v, .little);
}

pub inline fn readU16(buf: []const u8, off: usize) u16 {
    return std.mem.readInt(u16, buf[off..][0..2], .little);
}

pub inline fn readU32(buf: []const u8, off: usize) u32 {
    return std.mem.readInt(u32, buf[off..][0..4], .little);
}

pub inline fn readU64(buf: []const u8, off: usize) u64 {
    return std.mem.readInt(u64, buf[off..][0..8], .little);
}

pub fn computePeChecksum(img: []const u8, checksum_field_off: usize) u32 {
    var sum: u64 = 0;
    var i: usize = 0;
    while (i + 1 < img.len) : (i += 2) {
        if (i == checksum_field_off or i == checksum_field_off + 2) continue;
        const w: u64 = readU16(img, i);
        sum += w;
        sum = (sum & 0xFFFF) + (sum >> 16);
    }
    if ((img.len & 1) != 0) {
        sum += img[img.len - 1];
        sum = (sum & 0xFFFF) + (sum >> 16);
    }
    sum = (sum & 0xFFFF) + (sum >> 16);
    return @truncate(sum + img.len);
}

pub fn buildSyntheticPe64(allocator: std.mem.Allocator) ![]u8 {
    const file_align: u32 = 0x200;
    const total_size: usize = 0x1000;
    var img = try allocator.alloc(u8, total_size);
    @memset(img, 0);

    // 1. DOS Header + Stub (e_lfanew = 0x80)
    writeU16(img, 0, IMAGE_DOS_SIGNATURE);
    writeU16(img, 2, 0x90);
    writeU16(img, 4, 3);
    writeU16(img, 8, 4);
    writeU16(img, 24, 0x40);
    const lfanew: usize = 0x80;
    writeU32(img, 60, lfanew);
    const dos_msg = "This program cannot be run in DOS mode.\r\n$";
    @memcpy(img[0x4E .. 0x4E + dos_msg.len], dos_msg);

    // 2. NT Signature + COFF File Header (20 bytes at lfanew + 4)
    writeU32(img, lfanew, IMAGE_NT_SIGNATURE);
    const coff = lfanew + 4;
    writeU16(img, coff + 0, IMAGE_FILE_MACHINE_AMD64);
    writeU16(img, coff + 2, 5); // 5 sections: .text, .rdata, .idata, .edata, .reloc
    writeU32(img, coff + 4, 1734500000);
    writeU16(img, coff + 16, 240); // SizeOfOptionalHeader
    writeU16(img, coff + 18, 0x0022); // EXECUTABLE_IMAGE | LARGE_ADDRESS_AWARE

    // 3. OptionalHeader64 (240 bytes at coff + 20)
    const opt = coff + 20;
    writeU16(img, opt + 0, IMAGE_NT_OPTIONAL_HDR64_MAGIC);
    img[opt + 2] = 14;
    img[opt + 3] = 39;
    writeU32(img, opt + 4, 0x200); // SizeOfCode
    writeU32(img, opt + 8, 0x800); // SizeOfInitializedData
    writeU32(img, opt + 16, 0x1000); // AddressOfEntryPoint
    writeU32(img, opt + 20, 0x1000); // BaseOfCode
    writeU64(img, opt + 24, 0x0000000140000000); // ImageBase
    writeU32(img, opt + 32, 0x1000); // SectionAlignment
    writeU32(img, opt + 36, file_align); // FileAlignment
    writeU16(img, opt + 40, 10);
    writeU16(img, opt + 48, 10);
    writeU32(img, opt + 56, 0x6000); // SizeOfImage
    writeU32(img, opt + 60, 0x400); // SizeOfHeaders
    writeU16(img, opt + 68, 3); // IMAGE_SUBSYSTEM_WINDOWS_CUI
    writeU16(img, opt + 70, 0x8160); // DYNAMIC_BASE | NX_COMPAT | HIGH_ENTROPY_VA | TERMINAL_SERVER_AWARE
    writeU64(img, opt + 72, 0x100000);
    writeU64(img, opt + 80, 0x1000);
    writeU64(img, opt + 88, 0x100000);
    writeU64(img, opt + 96, 0x1000);
    writeU32(img, opt + 108, 16); // NumberOfRvaAndSizes

    const dd = opt + 112;
    // Export DataDirectory (RVA 0x4000, size 0x160)
    writeU32(img, dd + DIR_EXPORT * 8, 0x4000);
    writeU32(img, dd + DIR_EXPORT * 8 + 4, 0x160);
    // Import DataDirectory (RVA 0x3000, size 60)
    writeU32(img, dd + DIR_IMPORT * 8, 0x3000);
    writeU32(img, dd + DIR_IMPORT * 8 + 4, 60);
    // BaseReloc DataDirectory (RVA 0x5000, size 32)
    writeU32(img, dd + DIR_BASERELOC * 8, 0x5000);
    writeU32(img, dd + DIR_BASERELOC * 8 + 4, 32);
    // IAT DataDirectory (RVA 0x3080, size 48)
    writeU32(img, dd + DIR_IAT * 8, 0x3080);
    writeU32(img, dd + DIR_IAT * 8 + 4, 48);

    // 4. Section Table (5 * 40 bytes at opt + 240)
    const sections = [_]SectionSpec{
        .{ .name = ".text\x00\x00\x00".*, .virtual_address = 0x1000, .virtual_size = 0x140, .raw_ptr = 0x400, .raw_size = 0x200, .characteristics = 0x60000020 },
        .{ .name = ".rdata\x00\x00".*, .virtual_address = 0x2000, .virtual_size = 0x100, .raw_ptr = 0x600, .raw_size = 0x200, .characteristics = 0x40000040 },
        .{ .name = ".idata\x00\x00".*, .virtual_address = 0x3000, .virtual_size = 0x1E0, .raw_ptr = 0x800, .raw_size = 0x200, .characteristics = 0xC0000040 },
        .{ .name = ".edata\x00\x00".*, .virtual_address = 0x4000, .virtual_size = 0x160, .raw_ptr = 0xA00, .raw_size = 0x200, .characteristics = 0x40000040 },
        .{ .name = ".reloc\x00\x00".*, .virtual_address = 0x5000, .virtual_size = 0x040, .raw_ptr = 0xC00, .raw_size = 0x200, .characteristics = 0x42000040 },
    };

    const sec_table = opt + 240;
    for (sections, 0..) |s, idx| {
        const p = sec_table + idx * 40;
        @memcpy(img[p .. p + 8], &s.name);
        writeU32(img, p + 8, s.virtual_size);
        writeU32(img, p + 12, s.virtual_address);
        writeU32(img, p + 16, s.raw_size);
        writeU32(img, p + 20, s.raw_ptr);
        writeU32(img, p + 36, s.characteristics);
    }

    // 5. Populate .text (0x400) with synthetic x64 prologue + relocatable 64-bit addresses
    const text_raw: usize = 0x400;
    const text_stub = [_]u8{
        0x48, 0x83, 0xEC, 0x28, // sub rsp, 0x28
        0x48, 0xB8, 0x00, 0x00, 0x00, 0x40, 0x01, 0x00, 0x00, 0x00, // mov rax, 0x140000000 + ...
        0x48, 0xB9, 0x20, 0x20, 0x00, 0x40, 0x01, 0x00, 0x00, 0x00, // mov rcx, 0x140002020
        0xFF, 0x15, 0x70, 0x20, 0x00, 0x00, // call [rip+...]
        0x48, 0x83, 0xC4, 0x28, // add rsp, 0x28
        0xC3, // ret
    };
    @memcpy(img[text_raw .. text_raw + text_stub.len], &text_stub);
    writeU64(img, text_raw + 0x40, 0x0000000140002040);
    writeU64(img, text_raw + 0x58, 0x0000000140002080);

    // 6. Populate .rdata (0x600)
    const rdata_raw: usize = 0x600;
    const banner = "PE32+ COFF Section Codec Benchmark Payload\x00";
    @memcpy(img[rdata_raw .. rdata_raw + banner.len], banner);
    writeU64(img, rdata_raw + 0x40, 0x0000000140001000);

    // 7. Populate .idata (raw 0x800, RVA 0x3000)
    // Layout inside .idata (offset from 0x3000 / 0x800):
    //   0x00..0x3B: 3 x IMAGE_IMPORT_DESCRIPTOR (20 bytes each, last null)
    //   0x40..0x6F: ILT (OriginalFirstThunk) for KERNEL32 (3 u64s) + ADVAPI32 (3 u64s)
    //   0x80..0xAF: IAT (FirstThunk)
    //   0xC0..0xFF: DLL names ("KERNEL32.dll", "ADVAPI32.dll")
    //   0x100..0x1AF: IMAGE_IMPORT_BY_NAME entries
    const idata_raw: usize = 0x800;
    const idata_rva: u32 = 0x3000;

    // Descriptor 0: KERNEL32.dll
    writeU32(img, idata_raw + 0, idata_rva + 0x40); // OriginalFirstThunk
    writeU32(img, idata_raw + 12, idata_rva + 0xC0); // Name RVA
    writeU32(img, idata_raw + 16, idata_rva + 0x80); // FirstThunk (IAT)

    // Descriptor 1: ADVAPI32.dll
    writeU32(img, idata_raw + 20 + 0, idata_rva + 0x58); // OriginalFirstThunk
    writeU32(img, idata_raw + 20 + 12, idata_rva + 0xD0); // Name RVA
    writeU32(img, idata_raw + 20 + 16, idata_rva + 0x98); // FirstThunk

    const k32_name = "KERNEL32.dll\x00";
    const adv_name = "ADVAPI32.dll\x00";
    @memcpy(img[idata_raw + 0xC0 .. idata_raw + 0xC0 + k32_name.len], k32_name);
    @memcpy(img[idata_raw + 0xD0 .. idata_raw + 0xD0 + adv_name.len], adv_name);

    const imp_names = [_]struct { off: usize, hint: u16, name: []const u8 }{
        .{ .off = 0x100, .hint = 0x0120, .name = "ExitProcess\x00" },
        .{ .off = 0x118, .hint = 0x0244, .name = "VirtualAlloc\x00" },
        .{ .off = 0x130, .hint = 0x0088, .name = "CryptAcquireContextW\x00" },
        .{ .off = 0x150, .hint = 0x0091, .name = "CryptGenRandom\x00" },
    };
    for (imp_names) |im| {
        writeU16(img, idata_raw + im.off, im.hint);
        @memcpy(img[idata_raw + im.off + 2 .. idata_raw + im.off + 2 + im.name.len], im.name);
    }

    // KERNEL32 ILT & IAT
    writeU64(img, idata_raw + 0x40, idata_rva + 0x100);
    writeU64(img, idata_raw + 0x48, idata_rva + 0x118);
    writeU64(img, idata_raw + 0x80, idata_rva + 0x100);
    writeU64(img, idata_raw + 0x88, idata_rva + 0x118);
    // ADVAPI32 ILT & IAT
    writeU64(img, idata_raw + 0x58, idata_rva + 0x130);
    writeU64(img, idata_raw + 0x60, idata_rva + 0x150);
    writeU64(img, idata_raw + 0x98, idata_rva + 0x130);
    writeU64(img, idata_raw + 0xA0, idata_rva + 0x150);

    // 8. Populate .edata (raw 0xA00, RVA 0x4000)
    const edata_raw: usize = 0xA00;
    const edata_rva: u32 = 0x4000;
    const exp_dll = "glorp_codec.dll\x00";
    @memcpy(img[edata_raw + 0xA0 .. edata_raw + 0xA0 + exp_dll.len], exp_dll);

    // IMAGE_EXPORT_DIRECTORY (40 bytes at 0x00)
    writeU32(img, edata_raw + 12, edata_rva + 0xA0); // Name RVA
    writeU32(img, edata_raw + 16, 1); // Base ordinal
    writeU32(img, edata_raw + 20, 4); // NumberOfFunctions
    writeU32(img, edata_raw + 24, 4); // NumberOfNames
    writeU32(img, edata_raw + 28, edata_rva + 0x30); // AddressOfFunctions
    writeU32(img, edata_raw + 32, edata_rva + 0x48); // AddressOfNames
    writeU32(img, edata_raw + 36, edata_rva + 0x60); // AddressOfNameOrdinals

    const exp_syms = [_]struct { rva: u32, name_off: usize, name: []const u8 }{
        .{ .rva = 0x1000, .name_off = 0xB8, .name = "CodecClose\x00" },
        .{ .rva = 0x1020, .name_off = 0xC8, .name = "CodecDecode\x00" },
        .{ .rva = 0x1050, .name_off = 0xD8, .name = "CodecEncode\x00" },
        .{ .rva = 0x1090, .name_off = 0xE8, .name = "CodecVerify\x00" },
    };
    for (exp_syms, 0..) |es, i| {
        writeU32(img, edata_raw + 0x30 + i * 4, es.rva);
        writeU32(img, edata_raw + 0x48 + i * 4, edata_rva + @as(u32, @intCast(es.name_off)));
        writeU16(img, edata_raw + 0x60 + i * 2, @intCast(i));
        @memcpy(img[edata_raw + es.name_off .. edata_raw + es.name_off + es.name.len], es.name);
    }

    // 9. Populate .reloc (raw 0xC00, RVA 0x5000)
    const reloc_raw: usize = 0xC00;
    // Block 0: PageRVA 0x1000 (.text), SizeOfBlock 16 (4 entries)
    writeU32(img, reloc_raw + 0, 0x1000);
    writeU32(img, reloc_raw + 4, 16);
    writeU16(img, reloc_raw + 8, (IMAGE_REL_BASED_DIR64 << 12) | 0x006);
    writeU16(img, reloc_raw + 10, (IMAGE_REL_BASED_DIR64 << 12) | 0x010);
    writeU16(img, reloc_raw + 12, (IMAGE_REL_BASED_DIR64 << 12) | 0x040);
    writeU16(img, reloc_raw + 14, (IMAGE_REL_BASED_DIR64 << 12) | 0x058);

    // Block 1: PageRVA 0x2000 (.rdata), SizeOfBlock 16 (2 entries + 2 padding)
    writeU32(img, reloc_raw + 16, 0x2000);
    writeU32(img, reloc_raw + 20, 16);
    writeU16(img, reloc_raw + 24, (IMAGE_REL_BASED_DIR64 << 12) | 0x040);
    writeU16(img, reloc_raw + 26, 0); // IMAGE_REL_BASED_ABSOLUTE padding
    writeU16(img, reloc_raw + 28, 0);
    writeU16(img, reloc_raw + 30, 0);

    // Compute and write PE CheckSum
    const csum = computePeChecksum(img, opt + 64);
    writeU32(img, opt + 64, csum);
    return img;
}
