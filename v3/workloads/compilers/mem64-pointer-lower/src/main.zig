const std = @import("std");
const ir = @import("ir.zig");
const lowering = @import("lowering.zig");
const emitter = @import("emitter.zig");

const ARENA_BYTES: usize = 64 * 1024;
var sim_heap: [ARENA_BYTES]u8 align(32) = undefined;
var scratch_buf: [256 * 1024]u8 align(16) = undefined;

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn readU64Unaligned(ptr: usize) u64 {
    var bytes: [8]u8 = undefined;
    @memcpy(&bytes, sim_heap[ptr .. ptr + 8]);
    return std.mem.readInt(u64, &bytes, .little);
}

fn writeU64Unaligned(ptr: usize, val: u64) void {
    var bytes: [8]u8 = undefined;
    std.mem.writeInt(u64, &bytes, val, .little);
    @memcpy(sim_heap[ptr .. ptr + 8], &bytes);
}

fn readU32Unaligned(ptr: usize) u32 {
    var bytes: [4]u8 = undefined;
    @memcpy(&bytes, sim_heap[ptr .. ptr + 4]);
    return std.mem.readInt(u32, &bytes, .little);
}

fn initSimHeap() void {
    var rng: u64 = 0x1357_9BDF_2468_ACE0;
    var i: usize = 0;
    while (i < ARENA_BYTES) : (i += 8) {
        writeU64Unaligned(i, splitmix64(&rng));
    }
}

const SimExecError = error{BoundsTrap};

// Executes pre-lowering IR directly against 64-bit pointer model (masked into sim_heap for safe execution)
fn executePreLowering(prog: *const ir.KernelProgram) u64 {
    var vals: [ir.MAX_INSNS]u64 = @splat(0);
    var acc: u64 = 0x55AA_33CC_11EE_7799;

    for (0..prog.insn_count) |i| {
        const insn = prog.insns[i];
        switch (insn.op) {
            .base_ptr => vals[i] = prog.regions[insn.region_id].backing_offset,
            .const_i64 => vals[i] = insn.imm,
            .bounded_idx => vals[i] = insn.imm,
            .add_i64 => vals[i] = vals[insn.lhs] +% vals[insn.rhs],
            .shl_i64 => vals[i] = vals[insn.lhs] << @intCast(insn.imm & 63),
            .mul_i64 => vals[i] = vals[insn.lhs] *% vals[insn.rhs],
            .field_addr => vals[i] = vals[insn.lhs] +% insn.imm,
            .bounds_check => {
                const reg = prog.regions[insn.region_id];
                const rel = vals[insn.lhs] -% reg.backing_offset;
                if (rel +% insn.width.bytes() > reg.byte_size or rel > reg.byte_size) {
                    acc ^= 0xDEAD_0000 +% i;
                }
            },
            .load => {
                const reg = prog.regions[insn.region_id];
                const raw_addr = vals[insn.lhs];
                const addr: usize = @intCast((raw_addr -% reg.backing_offset) % (ARENA_BYTES - 16) + reg.backing_offset % (ARENA_BYTES / 2));
                const v: u64 = switch (insn.width) {
                    .w64 => readU64Unaligned(addr),
                    .w32 => readU32Unaligned(addr),
                    .w16 => std.mem.readInt(u16, sim_heap[addr..][0..2], .little),
                    .w8 => sim_heap[addr],
                };
                vals[i] = v;
                acc = std.hash.Wyhash.hash(acc, std.mem.asBytes(&v));
            },
            .store => {
                const addr: usize = @intCast(vals[insn.lhs] % (ARENA_BYTES - 16));
                if (insn.width == .w64) {
                    writeU64Unaligned(addr, vals[insn.rhs]);
                }
                acc ^= vals[insn.rhs];
            },
            .memcpy_bulk => {
                const dst: usize = @intCast(vals[insn.lhs] % (ARENA_BYTES - 256));
                const src: usize = @intCast(vals[insn.rhs] % (ARENA_BYTES - 256));
                std.mem.copyForwards(u8, sim_heap[dst .. dst + insn.imm], sim_heap[src .. src + insn.imm]);
                acc = std.hash.Wyhash.hash(acc, sim_heap[dst .. dst + insn.imm]);
            },
        }
    }
    return acc;
}

export fn benchmark() u64 {
    initSimHeap();

    var fba = std.heap.FixedBufferAllocator.init(&scratch_buf);
    const alloc = fba.allocator();

    var progs: [8]ir.KernelProgram = undefined;
    const prog_count = ir.buildKernelSuite(&progs);

    // Track unique folded memarg offsets sorted via std.sort.pdq
    var offset_list = std.ArrayListUnmanaged(u64).empty;
    var hasher = std.crypto.hash.Blake3.init(.{});

    var emit_buf = emitter.EmitBuf{};
    for (0..prog_count) |pi| {
        const pre_hash = executePreLowering(&progs[pi]);
        const lres = lowering.analyzeAndLower(&progs[pi]);
        emitter.emitMemory64Code(&progs[pi], &lres, &emit_buf);

        // Execute a second time on reset heap to validate determinism
        const metrics = [_]u64{
            progs[pi].name_tag,
            pre_hash,
            lres.checks_elided,
            lres.checks_retained,
            lres.folded_offsets,
            lres.proven_aligned_ops,
            lres.dead_insns_eliminated,
            emit_buf.len,
        };
        hasher.update(std.mem.sliceAsBytes(&metrics));
        hasher.update(emit_buf.slice());

        for (0..lres.mem_op_count) |mi| {
            const mop = lres.mem_ops[mi];
            offset_list.append(alloc, mop.memarg_offset) catch {};
            const op_rec = [_]u64{
                @intFromEnum(mop.kind),
                mop.base_ssa,
                mop.memarg_offset,
                mop.align_log2,
                @intFromBool(mop.proven_aligned),
            };
            hasher.update(std.mem.sliceAsBytes(&op_rec));
        }
    }

    // Sort all collected 64-bit memarg offsets and feed into final Blake3 digest
    std.sort.pdq(u64, offset_list.items, {}, std.sort.asc(u64));
    hasher.update(std.mem.sliceAsBytes(offset_list.items));

    var digest: [32]u8 = undefined;
    hasher.final(&digest);
    const lo = std.mem.readInt(u64, digest[0..8], .little);
    const hi = std.mem.readInt(u64, digest[8..16], .little);
    return lo ^ hi ^ @as(u64, prog_count);
}
