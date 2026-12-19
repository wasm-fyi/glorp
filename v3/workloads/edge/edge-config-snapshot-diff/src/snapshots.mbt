// Multi-PoP control-plane JSON snapshot corpus (valid transitions + invalid schema rollback candidates)

pub fn build_snapshot_json(pop_idx : Int, rev : Int, bad_schema : Bool) -> String {
  let pop_names = ["sjc-01", "fra-02", "nrt-04", "iad-03"]
  let pop_id = pop_names[pop_idx % pop_names.length()]
  let asn = 13335 + pop_idx * 100
  let tls_ver = if bad_schema && rev % 2 == 0 {
    "1.0"
  } else if rev >= 2 {
    "1.3"
  } else {
    "1.2"
  }
  let rps = 10000 + rev * 2500 + pop_idx * 500
  let burst = if bad_schema && rev % 2 == 1 { rps / 2 } else { rps * 2 }
  let ttl = if rev == 0 { 300 } else if rev == 1 { 900 } else { 3600 }
  let w0 = 100 + rev * 10
  let w1 = if rev >= 2 { 80 } else { 50 }
  let extra_upstream = if rev >= 2 {
    ",{\"host\":\"origin-canary.internal\",\"port\":8443,\"weight\":25,\"tls\":true}"
  } else {
    ""
  }
  let extra_waf = if rev >= 1 {
    ",{\"id\":\"waf-sqli-902\",\"action\":\"block\",\"score\":20}"
  } else {
    ""
  }
  let canary_flag = if rev >= 2 { "true" } else { "false" }

  let sb = StringBuilder()
  sb.write_string("{\"pop_id\":\"")
  sb.write_string(pop_id)
  sb.write_string("\",\"version\":")
  sb.write_string((rev + 1).to_string())
  sb.write_string(",\"bgp\":{\"asn\":")
  sb.write_string(asn.to_string())
  sb.write_string(",\"anycast\":true,\"communities\":[\"65001:100\",\"65001:")
  sb.write_string((200 + rev).to_string())
  sb.write_string("\"]},\"tls\":{\"min_version\":\"")
  sb.write_string(tls_ver)
  sb.write_string("\",\"ocsp_stapling\":true,\"ciphers\":[\"TLS_AES_128_GCM_SHA256\",\"TLS_CHACHA20_POLY1305_SHA256\"]}")
  sb.write_string(",\"cache\":{\"default_ttl\":")
  sb.write_string(ttl.to_string())
  sb.write_string(",\"stale_while_revalidate\":60,\"vary\":[\"Accept-Encoding\",\"Accept-Language\"]}")
  sb.write_string(",\"rate_limits\":{\"rps\":")
  sb.write_string(rps.to_string())
  sb.write_string(",\"burst\":")
  sb.write_string(burst.to_string())
  sb.write_string(",\"key\":\"client_ip\"}")
  sb.write_string(",\"flags\":{\"http3\":true,\"early_hints\":")
  sb.write_string(canary_flag)
  sb.write_string(",\"edge_kv\":true}")
  sb.write_string(",\"routing\":{\"strategy\":\"ewma\",\"upstreams\":[{\"host\":\"origin-primary.internal\",\"port\":443,\"weight\":")
  sb.write_string(w0.to_string())
  sb.write_string(",\"tls\":true},{\"host\":\"origin-backup.internal\",\"port\":443,\"weight\":")
  sb.write_string(w1.to_string())
  sb.write_string(",\"tls\":true}")
  sb.write_string(extra_upstream)
  sb.write_string("]},\"waf_rules\":[{\"id\":\"waf-xss-101\",\"action\":\"challenge\",\"score\":15}")
  sb.write_string(extra_waf)
  sb.write_string("]}")
  sb.to_string()
}
