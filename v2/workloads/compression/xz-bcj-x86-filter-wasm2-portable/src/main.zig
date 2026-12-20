const std = @import("std");
const crc64 = @import("crc64.zig");
const bcj_x86 = @import("bcj_x86.zig");
const bcj_arm64 = @import("bcj_arm64.zig");

// 1 MiB memory64 scratch arena, reset on every benchmark() invocation
var arena_mem: [1024 * 1024]u8 align(16) = undefined;

fn splitMix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn writeU32Le(buf: []u8, pos: usize, val: u32) void {
    buf[pos] = @truncate(val);
    buf[pos + 1] = @truncate(val >> 8);
    buf[pos + 2] = @truncate(val >> 16);
    buf[pos + 3] = @truncate(val >> 24);
}

fn synthesizeX86Stream(buf: []u8, seed: u64) void {
    var rng = seed;
    const targets = [_]u32{ 0x1000, 0x1480, 0x2240, 0x3800, 0x5100, 0x7420, 0x9800, 0xC400 };
    var i: usize = 0;
    while (i + 16 <= buf.len) {
        const r = splitMix64(&rng);
        const kind = r & 7;
        if (kind < 3) {
            // Function call: push rbp; mov rbp, rsp; call target
            buf[i] = 0x55;
            buf[i + 1] = 0x48;
            buf[i + 2] = 0x89;
            buf[i + 3] = 0xE5;
            buf[i + 4] = 0xE8;
            const t_idx: usize = @intCast((r >> 8) & 7);
            const target_addr = targets[t_idx];
            const pc: u32 = @truncate(i + 4 + 5);
            const rel: u32 = target_addr -% pc;
            writeU32Le(buf, i + 5, rel);
            i += 9;
        } else if (kind == 3) {
            // Tail jump: jmp target
            buf[i] = 0xE9;
            const t_idx: usize = @intCast((r >> 12) & 7);
            const target_addr = targets[t_idx];
            const pc: u32 = @truncate(i + 5);
            const rel: u32 = target_addr -% pc;
            writeU32Le(buf, i + 1, rel);
            buf[i + 5] = 0x90;
            i += 6;
        } else if (kind == 4) {
            // Arithmetic + return sequence
            buf[i] = 0x48;
            buf[i + 1] = 0x83;
            buf[i + 2] = 0xC0;
            buf[i + 3] = @truncate(r >> 16);
            buf[i + 4] = 0x5D;
            buf[i + 5] = 0xC3;
            i += 6;
        } else {
            // Literal / immediate payload
            var k: usize = 0;
            while (k < 8 and i + k < buf.len) : (k += 1) {
                const byte_val: u8 = @truncate(r >> @intCast(k * 8));
                // Avoid accidental 0xE8/0xE9 only where needed; natural data may contain them too
                buf[i + k] = byte_val;
            }
            i += 8;
        }
    }
    while (i < buf.len) : (i += 1) {
        buf[i] = 0x90;
    }
}

fn synthesizeArm64Stream(buf: []u8, seed: u64) void {
    var rng = seed;
    const bl_targets = [_]u32{ 0x1000, 0x2000, 0x3400, 0x4800, 0x6000, 0x8800, 0xA400, 0xD000 };
    const adrp_pages = [_]u32{ 0x10000, 0x11000, 0x12000, 0x18000 };
    var i: usize = 0;
    while (i + 4 <= buf.len) : (i += 4) {
        const r = splitMix64(&rng);
        const kind = r & 7;
        const pc: u32 = @truncate(i);
        var instr: u32 = undefined;
        if (kind < 3) {
            // BL target
            const t = bl_targets[@intCast((r >> 8) & 7)];
            const diff: u32 = (t -% pc) >> 2;
            instr = 0x94000000 | (diff & 0x03FFFFFF);
        } else if (kind == 3) {
            // ADRP x0, page
            const target_page = adrp_pages[@intCast((r >> 12) & 3)];
            const page_diff: u32 = (target_page >> 12) -% (pc >> 12);
            const imm: u32 = page_diff & 0x0003FFFF;
            instr = 0x90000000 | ((imm & 3) << 29) | ((imm & 0x0003FFFC) << 3) | ((0 -% (imm & 0x00020000)) & 0x00E00000);
        } else if (kind == 4) {
            // ADD x0, x0, #imm12
            instr = 0x91000000 | ((@as(u32, @truncate(r >> 16)) & 0xFFF) << 10);
        } else {
            // RET / STP / LDP non-branch instructions
            instr = 0xD65F03C0 ^ ((@as(u32, @truncate(r >> 20)) & 0xFF) << 16);
        }
        writeU32Le(buf, i, instr);
    }
}

// Mutually tail-recursive chunked filter pipeline over memory64 slices (forces real return_call)
noinline fn runX86ChunkEven(
    state: *bcj_x86.X86State,
    buf: []u8,
    offset: usize,
    chunk_size: usize,
    is_encoder: bool,
    acc_crc: u64,
) u64 {
    if (offset >= buf.len) return acc_crc;
    const end = @min(offset + chunk_size, buf.len);
    const processed = bcj_x86.filterX86(state, buf[offset..end], is_encoder);
    const step = if (end == buf.len) (end - offset) else processed;
    if (step == 0) return crc64.crc64Update(acc_crc, buf[offset..]);
    const next_crc = crc64.crc64Update(acc_crc, buf[offset .. offset + step]);
    const next_off = offset + step;
    if (next_off >= buf.len) return next_crc;
    return @call(.always_tail, runX86ChunkOdd, .{ state, buf, next_off, chunk_size, is_encoder, next_crc });
}

noinline fn runX86ChunkOdd(
    state: *bcj_x86.X86State,
    buf: []u8,
    offset: usize,
    chunk_size: usize,
    is_encoder: bool,
    acc_crc: u64,
) u64 {
    if (offset >= buf.len) return acc_crc;
    const end = @min(offset + chunk_size, buf.len);
    const processed = bcj_x86.filterX86(state, buf[offset..end], is_encoder);
    const step = if (end == buf.len) (end - offset) else processed;
    if (step == 0) return crc64.crc64Update(acc_crc, buf[offset..]);
    const next_crc = crc64.crc64Update(acc_crc, buf[offset .. offset + step]);
    const next_off = offset + step;
    if (next_off >= buf.len) return next_crc;
    return @call(.always_tail, runX86ChunkEven, .{ state, buf, next_off, chunk_size, is_encoder, next_crc });
}

noinline fn runArm64ChunkEven(
    buf: []u8,
    offset: usize,
    chunk_size: usize,
    is_encoder: bool,
    acc_crc: u64,
) u64 {
    if (offset >= buf.len) return acc_crc;
    const end = @min(offset + chunk_size, buf.len);
    const processed = bcj_arm64.filterArm64(offset, buf[offset..end], is_encoder);
    const next_crc = crc64.crc64Update(acc_crc, buf[offset .. offset + processed]);
    const next_off = offset + processed;
    if (next_off >= buf.len or processed == 0) return next_crc;
    return @call(.always_tail, runArm64ChunkOdd, .{ buf, next_off, chunk_size, is_encoder, next_crc });
}

noinline fn runArm64ChunkOdd(
    buf: []u8,
    offset: usize,
    chunk_size: usize,
    is_encoder: bool,
    acc_crc: u64,
) u64 {
    if (offset >= buf.len) return acc_crc;
    const end = @min(offset + chunk_size, buf.len);
    const processed = bcj_arm64.filterArm64(offset, buf[offset..end], is_encoder);
    const next_crc = crc64.crc64Update(acc_crc, buf[offset .. offset + processed]);
    const next_off = offset + processed;
    if (next_off >= buf.len or processed == 0) return next_crc;
    return @call(.always_tail, runArm64ChunkEven, .{ buf, next_off, chunk_size, is_encoder, next_crc });
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_mem);
    const alloc = fba.allocator();

    // Verify ECMA-182 CRC64 standard test vector "123456789" -> 0x995DC9BBDF1939FA
    const vec_crc = crc64.crc64("123456789");
    if (vec_crc != 0x995DC9BBDF1939FA) @trap();
    var digest: u64 = vec_crc;

    const stream_len: usize = 128 * 1024;
    const orig = alloc.alloc(u8, stream_len) catch unreachable;
    const work = alloc.alloc(u8, stream_len) catch unreachable;

    // Pass 1 & 2: x86 BCJ across 2 seeds
    var s: u64 = 0;
    while (s < 2) : (s += 1) {
        synthesizeX86Stream(orig, 0xA11CE5EED0000001 + s * 997);
        @memcpy(work, orig);

        const orig_crc = crc64.crc64(orig);

        // Encode chunked via tail-call pipeline
        var enc_state = bcj_x86.X86State{};
        const enc_crc = runX86ChunkEven(&enc_state, work, 0, 16384, true, 0);

        // Count normalized zero/FF high bytes to measure BCJ normalization effect
        var msb_zeros: u64 = 0;
        for (work) |b| {
            if (b == 0x00 or b == 0xFF) msb_zeros += 1;
        }

        // Decode chunked via tail-call pipeline
        var dec_state = bcj_x86.X86State{};
        const dec_crc = runX86ChunkEven(&dec_state, work, 0, 16384, false, 0);

        if (!std.mem.eql(u8, orig, work) or dec_crc != orig_crc) @trap();
        digest = (digest *% 0x100000001B3) ^ orig_crc ^ enc_crc ^ dec_crc ^ (msb_zeros << 1);
    }

    // Pass 3 & 4: ARM64 BCJ across 2 seeds
    s = 0;
    while (s < 2) : (s += 1) {
        synthesizeArm64Stream(orig, 0xBADC0DE123450001 + s * 1337);
        @memcpy(work, orig);

        const orig_crc = crc64.crc64(orig);
        const enc_crc = runArm64ChunkEven(work, 0, 16384, true, 0);
        const dec_crc = runArm64ChunkEven(work, 0, 16384, false, 0);

        if (!std.mem.eql(u8, orig, work) or dec_crc != orig_crc) @trap();
        digest = (digest *% 0x100000001B3) ^ orig_crc ^ enc_crc ^ dec_crc;
    }

    return digest;
}
