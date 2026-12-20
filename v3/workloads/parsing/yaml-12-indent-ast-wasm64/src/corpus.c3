module corpus;

const char[] YAML_CI_WORKFLOW =
`# CI Pipeline for glorp Wasm 2.0
name: build-and-verify
on: [push, pull_request]
env:
  RUSTFLAGS: "-C target-feature=+simd128"
  MAX_JOBS: 8
jobs:
  verify:
    runs-on: [ubuntu-latest, macos-15]
    description: >-
      Builds all v2 workloads across
      multiple compiler toolchains and
      verifies dual-oracle parity.
    steps:
      - name: checkout
        uses: actions/checkout@v4
        with:
          fetch-depth: 1
      - name: run-tests
        run: |
          echo "Running verify.mjs"
          node scripts/verify.mjs v2
          echo "Done"
`;

const char[] YAML_K8S_ANCHORS =
`defaults: &base_spec
  replicas: 3
  strategy: rolling
  limits: {cpu: "500m", memory: "512Mi"}

services:
  api:
    <<: *base_spec
    port: !!str 8080
    weight: !!float 42
    health:
      path: '/healthz'
      interval: 15
      enabled: true
  worker:
    <<: *base_spec
    replicas: 6
    tags: [async, simd128, "v2\nready"]
`;

const char[] YAML_MULTI_DOC =
`---
hex_val: 0xFF
oct_val: 0o755
neg_int: -42
pi_val: 3.14159
pos_inf: .inf
neg_inf: -.inf
not_a_num: .nan
nothing: ~
...
---
- - deep_a
  - deep_b
- name: first_item
  values: {x: 10, y: [1, 2, 3]}
- name: second_item
  quoted: 'it''s ok'
  escaped: "line1\nline2\t\x41\u00E9"
...
---
strip_block: |-
  alpha
  beta
keep_block: |+
  gamma

`;
