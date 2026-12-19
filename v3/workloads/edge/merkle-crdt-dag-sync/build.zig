const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.resolveTargetQuery(.{
        .cpu_arch = .wasm64,
        .os_tag = .freestanding,
        .cpu_features_add = std.Target.wasm.featureSet(&.{
            .bulk_memory,
            .bulk_memory_opt,
            .sign_ext,
            .nontrapping_fptoint,
            .mutable_globals,
            .multivalue,
            .reference_types,
            .simd128,
        }),
    });

    const exe = b.addExecutable(.{
        .name = "merkle-crdt-dag-sync",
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
    exe.initial_memory = 192 * 65536;
    exe.max_memory = 256 * 65536;

    b.installArtifact(exe);
}
