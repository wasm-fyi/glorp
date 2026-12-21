# Submit Glorp results from GitHub Actions

Add this file as `.github/workflows/glorp.yml`. Change `wazero` to your registered adapter or a canonical adapter-backend ID. [wasm.fyi runtime registry](https://wasm.fyi/runtimes)

```yaml
name: Glorp correctness
on: workflow_dispatch

jobs:
  glorp:
    permissions:
      contents: read
      id-token: write
      attestations: write
    uses: wasm-fyi/wasm.fyi/.github/workflows/submit-results.yml@main
    with:
      adapter: wazero
      publish: wasm.fyi
```

Use **Actions → Glorp correctness → Run workflow**. The reusable workflow builds the adapter from the pinned wasm.fyi registry and checks the entire pinned Glorp corpus on GitHub-hosted Ubuntu. The adapter must support that runner and build with its installed tools. The workflow checks published modules using the registered adapter implementation.

The workflow keeps the complete report and its GitHub/Sigstore attestation as a GitHub artifact. Set `publish: wasm.fyi` to also upload both and receive a public receipt. Omit `publish` or set it to `none` for GitHub artifact storage only.

Uploads require approval for the public repository that calls the workflow. The server matches the signer workflow, source commit and ref, and approved numeric repository ID before issuing a receipt. Complete runs with failed workload checks can still get a receipt, and the CI check turns red afterward. [Request upload access](https://github.com/wasm-fyi/glorp/issues/new?template=ci-submission.yml)

Receipts contain per-workload outcomes, the corpus and registry revisions, and the source repository and run identifiers. These are correctness checks on a shared CI runner. Official wasm.fyi performance results use the separate bare-metal capture process.
