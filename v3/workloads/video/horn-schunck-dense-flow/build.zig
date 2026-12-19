const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.resolveTargetQuery(.{
        .cpu_arch = .wasm64,
        .os_tag = .freestanding,
        .cpu_features_add = std.Target.wasm.featureSet(&.{
            .bulk_memory,
            .bulk_memory_opt,
            .extended_const,
            .multimemory,
            .multivalue,
            .mutable_globals,
            .nontrapping_fptoint,
            .reference_types,
            .relaxed_simd,
            .sign_ext,
            .simd128,
            .tail_call,
        }),
    });

    const exe = b.addExecutable(.{
        .name = "horn-schunck-dense-flow",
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
    exe.initial_memory = 64 * 65536;
    exe.max_memory = 128 * 65536;

    b.installArtifact(exe);
}
