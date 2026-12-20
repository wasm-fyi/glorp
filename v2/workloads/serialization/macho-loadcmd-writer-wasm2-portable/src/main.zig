const std = @import("std");
const writer = @import("macho_writer.zig");
const parser = @import("macho_parser.zig");

var heap_backing: [4 * 1024 * 1024]u8 align(16) = undefined;

inline fn fnvMix(h: u64, v: u64) u64 {
    return (h ^ v) *% 0x100000001b3;
}

fn runPipeline() !u64 {
    var fba = std.heap.FixedBufferAllocator.init(&heap_backing);
    const alloc = fba.allocator();

    const specs = [_]writer.ArchSpec{
        .{
            .cputype = 0x0100000c, // CPU_TYPE_ARM64
            .cpusubtype = 0,
            .page_align = 16384,
            .page_shift = 14,
            .code_words = 1024,
            .seed = 0x4D4143484F5F4152,
        },
        .{
            .cputype = 0x01000007, // CPU_TYPE_X86_64
            .cpusubtype = 3,
            .page_align = 4096,
            .page_shift = 12,
            .code_words = 1280,
            .seed = 0x4D4143484F5F5836,
        },
    };

    var slices: [2]writer.MachOBuildResult = undefined;
    for (specs, 0..) |sp, i| {
        slices[i] = try writer.buildSingleArchMachO(alloc, sp);
    }

    const fat_bin = try writer.buildUniversalFatBinary(alloc, &slices, &specs);
    const fat_digest = parser.verifyUniversalFatBinary(fat_bin);
    if (fat_digest == 0) return error.InvalidMachO;

    var fat_sha: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(fat_bin, &fat_sha, .{});

    var checksum: u64 = 0xcbf29ce484222325;
    checksum = fnvMix(checksum, fat_digest);
    checksum = fnvMix(checksum, fat_bin.len);
    checksum = fnvMix(checksum, std.mem.readInt(u64, fat_sha[0..8], .little));
    checksum = fnvMix(checksum, std.mem.readInt(u64, fat_sha[8..16], .little));
    checksum = fnvMix(checksum, slices[0].nsyms + slices[1].nsyms);
    checksum = fnvMix(checksum, slices[0].codesig_pages + slices[1].codesig_pages);
    checksum = fnvMix(checksum, @sizeOf(usize)); // Confirms wasm64 pointer width (8)
    return checksum;
}

export fn benchmark() u64 {
    return runPipeline() catch 0xDEAD_BEEF_6400_0001;
}
