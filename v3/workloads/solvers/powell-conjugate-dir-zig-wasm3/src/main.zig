const objectives = @import("objectives.zig");

export fn benchmark() u64 {
    return objectives.runSuite();
}
