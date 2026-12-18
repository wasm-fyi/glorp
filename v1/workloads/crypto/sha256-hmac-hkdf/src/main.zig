const std = @import("std");
const vectors = @import("vectors.zig");
const pipeline = @import("kdf_pipeline.zig");

var scratch_buf: [64 * 1024]u8 = undefined;

export fn benchmark() u64 {
    if (!vectors.verifyAllVectors()) {
        return 0xdead000100000001;
    }
    var fba = std.heap.FixedBufferAllocator.init(&scratch_buf);
    return pipeline.runPipeline(fba.allocator()) catch 0xdead000200000002;
}
