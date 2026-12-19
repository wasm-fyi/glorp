///|
pub fn build_mermaid_corpus() -> Array[String] {
  let d1 =
    #|flowchart TD
    #|  %% CI/CD Build and Canary Rollout Pipeline
    #|  classDef hot fill:#f96,stroke:#333,stroke-width:2px
    #|  Start(["Git Push / Tag"]) --> Lint["Run Clippy & Format"]
    #|  Lint --> Test{"Unit & Integration Tests?"}
    #|  Test -->|pass| Build[["Build Wasm 3.0 Release"]]
    #|  Test -->|fail| Notify["Notify Author"]:::hot
    #|  subgraph Deploy [Canary & Prod Deployment]
    #|    direction LR
    #|    Build ==>|artifact| Canary("Deploy 5% Canary")
    #|    Canary --> Metrics{"Error Rate < 0.1%?"}
    #|    Metrics -->|yes| Prod[("Promote 100% Fleet")]
    #|    Metrics -. rollback .-> Revert["Auto-Rollback"]:::hot
    #|  end
    #|  Prod --> Done(((Healthy)))
    #|  Revert --> Notify
  let d2 =
    #|flowchart LR
    #|  A["Client [Mobile / Web]"] -->|OAuth2 PKCE| GW{{API Gateway}}
    #|  subgraph AuthCluster [Zero-Trust Auth]
    #|    GW -->|JWT Verify| IdP[(Identity Store)]
    #|    IdP -->|claims| RBAC{Role Check}
    #|  end
    #|  RBAC -- "Allow: admin & writer" --> SvcA & SvcB
    #|  RBAC -- "Deny" --> Err403["403 Forbidden"]
    #|  SvcA & SvcB --> Bus[/Event Bus Kafka/]
    #|  Bus -. async audit .-> Audit[(Immutable Log)]
    #|  class Err403 hot
  let d3 =
    #|flowchart TD
    #|  Src["Source (.mbt / .zig)"] --> Lex["Tokenizer"] --> Parse["RD + Pratt Parser"]
    #|  Parse --> TypeCk{"Type & Linearity Check"}
    #|  subgraph Lowering [Wasm 3.0 Lowering]
    #|    TypeCk -->|ok| SSA["SSA Construction"]
    #|    subgraph Opts [Optimization Passes]
    #|      SSA --> Loop["Loop Fusion"]
    #|      Loop --> RegAlloc["Stackify"]
    #|      RegAlloc -. iterate .-> Loop
    #|    end
    #|    Opts ==> Emit[["Emit WasmGC + exnref"]]
    #|  end
    #|  Emit <--> Verify((("V8 + Wasmtime")))
  [d1, d2, d3]
}
