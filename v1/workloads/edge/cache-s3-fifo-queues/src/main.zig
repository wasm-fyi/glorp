const std = @import("std");
const s3 = @import("s3fifo.zig");
const wgen = @import("workload_gen.zig");

var g_heap_buf: [512 * 1024]u8 = undefined;

fn verifyS3FifoInvariants(alloc: std.mem.Allocator) !bool {
    // 20-slot cache -> small = 2, main = 18, ghost = 18
    var cache = try s3.S3FifoCache.init(alloc, 20);

    // 1. Insert hot key 100 and hit it so freq >= 1
    cache.put(100, 1001);
    if (cache.get(100) == null) return false;

    // 2. Push one-hit wonders 200, 201, 202 into Small -> 100 should promote to Main, 200/201 evict to Ghost
    cache.put(200, 2001);
    cache.put(201, 2002);
    cache.put(202, 2003);
    if (cache.promotions_to_main == 0) return false;
    if (cache.get(100) == null) return false; // 100 survived in Main!
    if (cache.get(200) != null) return false; // one-hit wonder 200 was evicted to Ghost!

    // 3. Re-request 200 -> rescued from Ghost directly into Main!
    cache.put(200, 2009);
    if (cache.ghost_rescues != 1) return false;
    if (!cache.verifyIntegrity()) return false;

    return true;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_heap_buf);
    const alloc = fba.allocator();

    const inv_ok = verifyS3FifoInvariants(alloc) catch return 0xDEAD_0001;
    if (!inv_ok) return 0xDEAD_0002;

    fba.reset();
    const res1 = wgen.runScanResistanceTrace(alloc, 256) catch return 0xDEAD_0003;
    // S3-FIFO must outperform plain FIFO on scan-heavy trace!
    if (res1.s3_hits <= res1.fifo_hits) return 0xDEAD_0004;

    fba.reset();
    const res2 = wgen.runScanResistanceTrace(alloc, 512) catch return 0xDEAD_0005;
    if (res2.s3_hits <= res2.fifo_hits) return 0xDEAD_0006;

    var hasher = std.hash.Fnv1a_64.init();
    var buf: [16]u8 = undefined;
    std.mem.writeInt(u64, buf[0..8], res1.checksum, .little);
    std.mem.writeInt(u64, buf[8..16], res2.checksum, .little);
    hasher.update(&buf);
    return hasher.final();
}
