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
        .name = "crdt-automerge-columnar",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = .ReleaseSafe,
            .strip = true,
        }),
        .use_llvm = true,
    });

    exe.entry = .disabled;
    exe.rdynamic = true;
    exe.export_memory = true;
    exe.initial_memory = 256 * 65536; // 16 MiB
    exe.max_memory = 512 * 65536; // 32 MiB

    b.installArtifact(exe);
}
