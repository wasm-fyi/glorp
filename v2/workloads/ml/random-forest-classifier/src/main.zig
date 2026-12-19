const std = @import("std");
const telemetry = @import("telemetry.zig");
const cart = @import("cart.zig");

// Static arena backing FixedBufferAllocator so repeated calls are 100% idempotent
var arena_buf: [512 * 1024]u8 align(16) = undefined;

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    const alloc = fba.allocator();

    const train_set = alloc.create([telemetry.TRAIN_SAMPLES]telemetry.Sample) catch unreachable;
    const test_set = alloc.create([telemetry.TEST_SAMPLES]telemetry.Sample) catch unreachable;
    const forest = alloc.create(cart.RandomForest) catch unreachable;
    const scratch = alloc.alloc(u16, telemetry.TRAIN_SAMPLES * 2) catch unreachable;

    telemetry.generateDataset(train_set, test_set, 0x51A7E290F00DFACE);
    forest.initInPlace();
    forest.train(train_set, scratch, 0xBEEFCACE12345678);

    var hasher = std.hash.Fnv1a_64.init();

    // Tally out-of-bag classification accuracy across bagged trees
    var oob_correct: u32 = 0;
    var oob_evaluated: u32 = 0;
    for (0..telemetry.TRAIN_SAMPLES) |i| {
        if (forest.oob_counts[i] > 0) {
            const pred = cart.argmax4(forest.oob_votes[i]);
            if (pred == train_set[i].label) oob_correct += 1;
            oob_evaluated += 1;
        }
    }
    hasher.update(std.mem.asBytes(&oob_correct));
    hasher.update(std.mem.asBytes(&oob_evaluated));

    // Classify all 128 test telemetry vectors and quantize weighted probabilities via trunc_sat
    var test_correct: u32 = 0;
    for (test_set) |*sample| {
        const probs = forest.predictSample(&sample.features);
        const pred = cart.argmax4(probs);
        if (pred == sample.label) test_correct += 1;

        const scaled = @min(
            @max(probs * @as(@Vector(4, f32), @splat(10000.0)), @as(@Vector(4, f32), @splat(0.0))),
            @as(@Vector(4, f32), @splat(10000.0)),
        );
        const q: @Vector(4, i32) = @intFromFloat(scaled);
        const q_arr: [4]i32 = q;
        hasher.update(std.mem.asBytes(&q_arr));
        hasher.update(&[_]u8{pred});
    }
    hasher.update(std.mem.asBytes(&test_correct));

    return hasher.final();
}
