// Realistic Edge/CDN & API Gateway JSON documents (parsed via moonbitlang/core/json)
// plus 18 substantive multi-stage jq filter pipelines

priv struct JqPipeline {
  name : String
  doc_kind : Int // 0 = catalog, 1 = telemetry, 2 = k8s_mesh
  filter : String
}

fn get_jq_pipelines() -> Array[JqPipeline] {
  [
    // Classic spec pipeline: .items[] | select(.active) | {id, score}
    {
      name: "active-items-projection",
      doc_kind: 0,
      filter: ".items[] | select(.active) | {id, score}",
    },
    // Multi-stage filter, sort_by, slice, and string interpolation
    {
      name: "top-active-formatted",
      doc_kind: 0,
      filter: "[.items[] | select(.active and .score >= 70)] | sort_by(-.score) | .[0:8] | map(\"\\(.id):\\(.region)=\\(.score)\")",
    },
    // group_by + reduce aggregation per region
    {
      name: "region-score-stats",
      doc_kind: 0,
      filter: ".items | group_by(.region) | map({region: .[0].region, count: length, active: ([.[] | select(.active)] | length), avg_score: (([.[].score] | add) / length | round)})",
    },
    // reduce to build indexed lookup map
    {
      name: "reduce-tier-buckets",
      doc_kind: 0,
      filter: "reduce .items[] as $it ({}; . + {($it.tier): ((.[$it.tier] // 0) + $it.score)})",
    },
    // foreach running cumulative score with limit
    {
      name: "foreach-running-sum",
      doc_kind: 0,
      filter: "[limit(12; foreach (.items[] | select(.active)) as $x (0; . + $x.score; {id: $x.id, cum: .}))]",
    },
    // User-defined recursive def function (weighted rank decay + factorial/step)
    {
      name: "def-recursive-scoring",
      doc_kind: 0,
      filter: "def boost($k): if .score >= 90 then .score * $k else .score + 5 end; [.items[] | select(.tags | contains([\"edge\"])) | {id, boosted: boost(1.25)}]",
    },
    // try/catch error trap & optional suppression on division & bad indexing
    {
      name: "try-catch-safe-ratio",
      doc_kind: 0,
      filter: ".items[] | {id, ratio: (try (.score / .errors) catch \"div0\"), opt_tag: (.meta.canary? // \"none\")}",
    },
    // walk() recursive tree redaction of secret/token fields
    {
      name: "walk-redact-secrets",
      doc_kind: 0,
      filter: "walk(if type == \"object\" and has(\"secret_token\") then del(.secret_token) + {redacted: true} else . end) | .items | length",
    },
    // with_entries key normalization
    {
      name: "with-entries-normalize",
      doc_kind: 0,
      filter: ".config | with_entries({key: (.key | ascii_upcase), value: .value})",
    },
    // === Telemetry & CDN Edge Log Pipelines ===
    {
      name: "telemetry-slow-5xx-alerts",
      doc_kind: 1,
      filter: ".events[] | select(.status >= 500 or .latency_ms > 250) | {pop, route, status, severity: (if .status >= 500 then \"crit\" else \"warn\" end)}",
    },
    {
      name: "telemetry-pop-p95-summary",
      doc_kind: 1,
      filter: ".events | group_by(.pop) | map({pop: .[0].pop, reqs: length, max_ms: ([.[].latency_ms] | max), min_ms: ([.[].latency_ms] | min), bytes_kb: (([.[].bytes] | add) / 1024 | floor)})",
    },
    {
      name: "telemetry-unique-routes-split",
      doc_kind: 1,
      filter: "[.events[].route | ltrimstr(\"/\") | split(\"/\") | .[0:2] | join(\"/\")] | unique | reverse",
    },
    {
      name: "telemetry-waf-error-guard",
      doc_kind: 1,
      filter: "[.events[] | try (if .waf_score > 80 then error(\"waf-block:\" + .pop) else {ok: true, pop} end) catch {blocked: .}]",
    },
    // === Kubernetes Service Mesh Discovery Pipelines ===
    {
      name: "k8s-healthy-endpoints-flatten",
      doc_kind: 2,
      filter: "[.services[] | .name as $svc | .endpoints[] | select(.ready and (.weight > 0)) | {service: $svc, addr: \"\\(.ip):\\(.port)\", zone}]",
    },
    {
      name: "k8s-recurse-latency-scan",
      doc_kind: 2,
      filter: "[.. | objects | select(has(\"latency_ms\")) | .latency_ms] | {count: length, total: add, max: max}",
    },
    {
      name: "k8s-zone-capacity-reduce",
      doc_kind: 2,
      filter: "reduce (.services[].endpoints[] | select(.ready)) as $ep ({}; . + {($ep.zone): ((.[$ep.zone] // 0) + $ep.weight)})",
    },
    {
      name: "k8s-def-recurse-tree-depth",
      doc_kind: 2,
      filter: "def sum_weights: reduce .[] as $e (0; . + $e.weight); [.services[] | {name, total_w: (.endpoints | sum_weights), all_ready: (.endpoints | all(.ready))}] | sort_by(.total_w)",
    },
    {
      name: "k8s-deep-merge-overrides",
      doc_kind: 2,
      filter: "(.defaults * .overrides) | to_entries | map({k: .key, t: (.value | type)}) | sort_by(.k)",
    },
  ]
}

// Generate rich deterministic JSON strings (parsed via moonbitlang/core/json @json.parse!)
fn generate_catalog_json(seed_round : Int) -> String {
  let regions = ["us-west", "us-east", "eu-central", "ap-tokyo"]
  let tiers = ["gold", "silver", "bronze"]
  let sb = StringBuilder(capacity=4096)
  sb.write_string("{\"config\":{\"max_rps\":12000,\"canary_pct\":15,\"edge_tls\":\"1.3\",\"region_mode\":\"active-active\"},\"items\":[")
  for i = 0; i < 48; i = i + 1 {
    if i > 0 {
      sb.write_char(',')
    }
    let id = "item-" + (seed_round * 100 + i).to_string()
    let active = if (i + seed_round) % 3 != 0 { "true" } else { "false" }
    let score = 45 + ((i * 19 + seed_round * 11) % 56)
    let errs = (i + seed_round) % 4 // 0 triggers try/catch div-by-zero!
    let reg = regions[(i + seed_round) % 4]
    let tier = tiers[(i * 7 + seed_round) % 3]
    let tag2 = if i % 2 == 0 { "\"edge\"" } else { "\"origin\"" }
    sb.write_string("{\"id\":\"")
    sb.write_string(id)
    sb.write_string("\",\"active\":")
    sb.write_string(active)
    sb.write_string(",\"score\":")
    sb.write_string(score.to_string())
    sb.write_string(",\"errors\":")
    sb.write_string(errs.to_string())
    sb.write_string(",\"region\":\"")
    sb.write_string(reg)
    sb.write_string("\",\"tier\":\"")
    sb.write_string(tier)
    sb.write_string("\",\"tags\":[\"v3\",")
    sb.write_string(tag2)
    sb.write_string("]")
    if i % 5 == 0 {
      sb.write_string(",\"secret_token\":\"tok_live_")
      sb.write_string(i.to_string())
      sb.write_string("\"")
    }
    if i % 4 == 0 {
      sb.write_string(",\"meta\":{\"canary\":\"v2-pop\"}")
    } else if i % 4 == 1 {
      sb.write_string(",\"meta\":null")
    }
    sb.write_char('}')
  }
  sb.write_string("]}")
  sb.to_string()
}

fn generate_telemetry_json(seed_round : Int) -> String {
  let pops = ["sjc", "iad", "fra", "nrt", "sin"]
  let routes = [
    "/api/v1/checkout",
    "/api/v2/payments/auth",
    "/static/js/app.bundle",
    "/api/v1/catalog/search",
    "/graphql/query",
  ]
  let statuses = [200, 200, 204, 304, 429, 502, 503]
  let sb = StringBuilder(capacity=4096)
  sb.write_string("{\"cluster\":\"edge-mesh-v3\",\"events\":[")
  for i = 0; i < 60; i = i + 1 {
    if i > 0 {
      sb.write_char(',')
    }
    let pop = pops[(i + seed_round) % 5]
    let route = routes[(i * 3 + seed_round) % 5]
    let status = statuses[(i * 5 + seed_round) % 7]
    let lat = 12 + ((i * 37 + seed_round * 23) % 340)
    let bytes = 512 + ((i * 193 + seed_round * 71) % 16384)
    let waf = (i * 17 + seed_round * 13) % 100
    sb.write_string("{\"pop\":\"")
    sb.write_string(pop)
    sb.write_string("\",\"route\":\"")
    sb.write_string(route)
    sb.write_string("\",\"status\":")
    sb.write_string(status.to_string())
    sb.write_string(",\"latency_ms\":")
    sb.write_string(lat.to_string())
    sb.write_string(",\"bytes\":")
    sb.write_string(bytes.to_string())
    sb.write_string(",\"waf_score\":")
    sb.write_string(waf.to_string())
    sb.write_char('}')
  }
  sb.write_string("]}")
  sb.to_string()
}

fn generate_k8s_mesh_json(seed_round : Int) -> String {
  let svcs = ["payments-api", "order-engine", "edge-auth", "search-index", "cart-store", "telemetry-sink"]
  let zones = ["us-west-2a", "us-west-2b", "eu-central-1a", "ap-northeast-1c"]
  let sb = StringBuilder(capacity=4096)
  sb.write_string("{\"defaults\":{\"timeout\":{\"connect_ms\":250,\"read_ms\":1500},\"retries\":3,\"tls\":true},\"overrides\":{\"timeout\":{\"read_ms\":900},\"canary\":true},\"services\":[")
  for s = 0; s < svcs.length(); s = s + 1 {
    if s > 0 {
      sb.write_char(',')
    }
    sb.write_string("{\"name\":\"")
    sb.write_string(svcs[s])
    sb.write_string("\",\"endpoints\":[")
    for e = 0; e < 6; e = e + 1 {
      if e > 0 {
        sb.write_char(',')
      }
      let ready = if (s + e + seed_round) % 5 != 0 { "true" } else { "false" }
      let weight = 10 + ((s * 11 + e * 7 + seed_round * 3) % 90)
      let lat = 4 + ((s * 13 + e * 17 + seed_round * 5) % 85)
      let port = 8080 + e
      let zone = zones[(s + e + seed_round) % 4]
      sb.write_string("{\"ip\":\"10.42.")
      sb.write_string(s.to_string())
      sb.write_char('.')
      sb.write_string((10 + e).to_string())
      sb.write_string("\",\"port\":")
      sb.write_string(port.to_string())
      sb.write_string(",\"ready\":")
      sb.write_string(ready)
      sb.write_string(",\"weight\":")
      sb.write_string(weight.to_string())
      sb.write_string(",\"latency_ms\":")
      sb.write_string(lat.to_string())
      sb.write_string(",\"zone\":\"")
      sb.write_string(zone)
      sb.write_string("\"}")
    }
    sb.write_string("]}")
  }
  sb.write_string("]}")
  sb.to_string()
}
