const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.resolveTargetQuery(.{
        .cpu_arch = .wasm64,
        .os_tag = .freestanding,
        .cpu_features_add = std.Target.wasm.featureSet(&.{
            .bulk_memory,
            .exception_handling,
            .sign_ext,
            .nontrapping_fptoint,
            .mutable_globals,
            .multivalue,
            .reference_types,
            .extended_const,
        }),
    });

    const optimize = b.option(
        std.builtin.OptimizeMode,
        "optimize",
        "Optimization mode (default: small)",
    ) orelse .small;

    const exe = b.addExecutable(.{
        .name = "pe-coff-section-codec",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .strip = true,
        }),
    });

    exe.entry = .disabled;
    exe.rdynamic = true;
    exe.export_memory = true;
    exe.import_symbols = true;

    b.installArtifact(exe);
}
