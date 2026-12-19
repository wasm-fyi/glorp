const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.resolveTargetQuery(.{
        .cpu_arch = .wasm64,
        .os_tag = .freestanding,
        .cpu_features_add = std.Target.wasm.featureSet(&.{
            .simd128,
            .relaxed_simd,
            .bulk_memory,
            .bulk_memory_opt,
            .sign_ext,
            .nontrapping_fptoint,
            .mutable_globals,
            .multivalue,
            .reference_types,
            .extended_const,
        }),
    });

    const exe = b.addExecutable(.{
        .name = "options-greeks-aad-tape",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = .ReleaseFast,
            .strip = true,
        }),
        .use_llvm = true,
    });

    exe.entry = .disabled;
    exe.rdynamic = true;
    exe.export_memory = true;
    exe.initial_memory = 1536 * 65536; // 96 MiB for Memory64 Wengert tape + adjoint buffer
    exe.max_memory = 2048 * 65536; // 128 MiB ceiling

    b.installArtifact(exe);
}
