load("//build_defs:rules.bzl", "j2wasm_application", "j2wasm_library")

j2wasm_library(name = "mosaic", srcs = ["Mosaic.java"])

j2wasm_application(
    name = "application",
    entry_points = ["org.wasmfyi.glorp.Mosaic#benchmark"],
    deps = [":mosaic"],
)
