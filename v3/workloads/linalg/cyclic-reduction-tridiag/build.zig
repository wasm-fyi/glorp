const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.resolveTargetQuery(.{
        .cpu_arch = .wasm64,
        .os_tag = .freestanding,
        .cpu_features_add = std.Target.wasm.featureSet(&.{
            .bulk_memory,
            .sign_ext,
            .nontrapping_fptoint,
            .extended_const,
            .multivalue,
            .mutable_globals,
            .reference_types,
            .simd128,
            .relaxed_simd,
            .tail_call,
            .multimemory,
        }),
    });

    const optimize = b.option(
        std.builtin.OptimizeMode,
        "optimize",
        "Optimization mode (default: fast)",
    ) orelse .fast;

    const exe = b.addExecutable(.{
        .name = "cyclic-reduction-tridiag",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .strip = true,
        }),
    });

    exe.entry = .disabled;
    exe.rdynamic = true;

    b.installArtifact(exe);
}
