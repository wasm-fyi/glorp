const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.resolveTargetQuery(.{
        .cpu_arch = .wasm64,
        .os_tag = .freestanding,
        .cpu_features_add = std.Target.wasm.featureSet(&.{
            .simd128,
            .relaxed_simd,
            .bulk_memory,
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

    const mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .strip = true,
    });
    mod.addCSourceFile(.{
        .file = b.path("src/simd_scan.c"),
        .flags = &.{ "-std=c11", "-O2", "-msimd128", "-mrelaxed-simd", "-mbulk-memory", "-fno-builtin" },
    });

    const exe = b.addExecutable(.{
        .name = "csv-mem64-hugefile",
        .root_module = mod,
    });

    exe.entry = .disabled;
    exe.rdynamic = true;

    b.installArtifact(exe);
}
