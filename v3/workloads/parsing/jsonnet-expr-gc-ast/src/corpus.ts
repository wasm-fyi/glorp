export function buildJsonnetCorpus(): string[] {
  return [
    // 1. Multi-service Kubernetes/infrastructure Jsonnet template with local, +: merge, self/super, comprehensions
    `
// Service deployment template
local env = 'prod';
local region = 'us-west-2';
local makePort(name, port=8080) = {
  name: name,
  containerPort: port,
  protocol: 'TCP',
};

local BaseService = {
  apiVersion: 'apps/v1',
  kind: 'Deployment',
  metadata+: {
    labels+: {
      env: env,
      region: region,
      managedBy: 'jsonnet',
    },
  },
  spec+: {
    replicas: if env == 'prod' then 3 else 1,
    ports: [makePort('http', 8080), makePort('metrics', 9090)],
  },
};

{
  local workers = ['auth', 'ingest', 'query', 'compact'],
  services: {
    [w + '-' + env]: BaseService + {
      metadata+: {
        name: w + '-svc',
        annotations+: {
          parentKind: super.kind,
          routePrefix: '/' + w,
        },
      },
      spec+: {
        replicas: super.replicas + (if w == 'query' then 2 else 0),
        shards: [
          { shardId: i, active: (i % 2) == 0, host: self.shardId + '.' + w }
          for i in [0, 1, 2, 3]
          if i >= 1
        ],
      },
    }
    for w in workers
    if w != 'deprecated'
  },
}
`,
    // 2. Jsonnet OOP inheritance with +:: hidden deep merge, text blocks |||, verbatim strings, assert
    `
local mergeTags(base, extra) = base + { tags+: extra };
local BaseConfig = {
  timeoutMs:: 1500,
  banner: |||
    glorp jsonnet v3 config
    tier=wasm3 gc
  |||,
  verbatim: @"C:\\glorp\\""data""",
  endpoints+: ['https://primary.internal'],
  validate(x):: if x > 0 then x else error 'invalid positive value',
};

BaseConfig {
  assert 'endpoints' in super : 'missing base endpoints',
  timeoutMs+:: 500,
  endpoints+: ['https://replica.internal'],
  matrix: [
    [x * 10 + y for y in [1, 2, 3] if y != 2]
    for x in [1, 2, 3]
  ],
  effectiveTimeout: self.timeoutMs + super.timeoutMs,
  nested: mergeTags({ tags: { a: 1 } }, { b: 2, c: 3 }),
}
`,
  ];
}
