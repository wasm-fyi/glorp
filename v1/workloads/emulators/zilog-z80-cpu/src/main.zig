const std = @import("std");
const Z80 = @import("cpu.zig").Z80;
const programs = @import("programs.zig");

/// Static Z80 machine instance (64KB RAM + CPU state), cleanly reset on every benchmark call.
var machine: Z80 = undefined;

pub export fn benchmark() u64 {
    var hasher = std.hash.Fnv1a_64.init();

    // Run all 5 substantive Z80 CPU verification & workload suites
    if (!programs.runBcdDaaSuite(&machine, &hasher)) return 0xDEAD_0001;
    if (!programs.runIndexedSortBlockSuite(&machine, &hasher)) return 0xDEAD_0002;
    if (!programs.runShadowBankAndIoSuite(&machine, &hasher)) return 0xDEAD_0003;
    if (!programs.runInterruptModesSuite(&machine, &hasher)) return 0xDEAD_0004;
    if (!programs.runPrimeSieveSuite(&machine, &hasher)) return 0xDEAD_0005;

    return hasher.final();
}
