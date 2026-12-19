const std = @import("std");
const val = @import("value.zig");
const vm_mod = @import("vm.zig");
const corpus = @import("corpus.zig");

var g_heap_buf: [1024 * 1024]u8 align(16) = undefined;

fn fnv64(h: u64, x: u64) u64 {
    return (h ^ x) *% 1099511628211;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_heap_buf);
    const alloc = fba.allocator();

    var h: u64 = 14695981039346656037;
    for (0..8) |epoch| {
        fba.reset();
        var vm = vm_mod.YarvVM.init(alloc, &corpus.ALL_ISEQS, &corpus.NATIVE_FNS) catch return 0xDEAD;
        corpus.setupClasses(&vm) catch return 0xDEAD;

        const root_self = vm.allocObject(.c_object) catch return 0xDEAD;
        const poly_arr = corpus.buildPolyReceivers(&vm, @intCast(epoch * 11 + 3)) catch return 0xDEAD;
        const bias = val.Value.fixnum(@intCast(epoch * 5 + 7));

        const res = vm.runEntry(0, root_self, &.{ bias, poly_arr }) catch return 0xDEAD;
        h = fnv64(h, val.hashValue(res));
        h = fnv64(h, vm.ic_hits);
        h = fnv64(h, vm.ic_misses);
        h = fnv64(h, vm.ic_invalidations);
        h = fnv64(h, vm.block_invokes);
        h = fnv64(h, vm.splats);
        h = fnv64(h, vm.insns_executed);
    }
    return h;
}
