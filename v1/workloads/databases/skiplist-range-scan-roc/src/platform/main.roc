platform ""
    requires {} { main! : () => I32 }
    exposes []
    packages {}
    provides { "roc_main": main_for_host! }
    targets: {
        inputs_dir: "targets/",
        wasm32: { inputs: ["host.o", app], exports: ["benchmark"] },
    }

main_for_host! : () => I32
main_for_host! = main!
