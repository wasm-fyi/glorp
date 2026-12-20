load("//build_defs:rules.bzl", "j2wasm_application", "j2wasm_library")
j2wasm_library(name = "candidate", srcs = ["Workload.java"])
j2wasm_application(name = "application", entry_points = ["Workload#benchmark"], deps = [":candidate"])
