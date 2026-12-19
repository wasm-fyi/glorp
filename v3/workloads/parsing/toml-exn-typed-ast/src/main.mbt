///|
fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
fn hash_str(h : UInt64, s : String) -> UInt64 {
  let mut acc = fnv_mix(h, s.length().to_uint64())
  for i = 0; i < s.length(); i = i + 1 {
    acc = fnv_mix(acc, s[i].to_uint64())
  }
  acc
}

///|
priv struct TomlCase {
  src : String
  expect_err : Int // 0=ok, 1=DuplicateKey, 2=TableRedefinition, 3=ClosedInlineTable, 4=InvalidEscape, 5=InvalidNumber, 6=UnterminatedString
  expect_line : Int
}

///|
fn hash_table(h : UInt64, tbl : TomlTable, keys_seen : @hashset.HashSet[String]) -> UInt64 {
  let mut acc = fnv_mix(h, tbl.order.length().to_uint64())
  for k in tbl.order {
    keys_seen.insert(k)
    acc = hash_str(acc, k)
    match tbl.entries.get(k) {
      Some(v) => acc = hash_value(acc, v, keys_seen)
      None => ()
    }
  }
  acc
}

///|
fn hash_value(h : UInt64, v : TomlValue, keys_seen : @hashset.HashSet[String]) -> UInt64 {
  match v {
    TTable(t) => hash_table(fnv_mix(h, 11UL), t, keys_seen)
    TArray(arr) => {
      let mut acc = fnv_mix(h, 12UL + arr.length().to_uint64())
      for item in arr {
        acc = hash_value(acc, item, keys_seen)
      }
      acc
    }
    TArrayOfTables(tbls) => {
      let mut acc = fnv_mix(h, 13UL + tbls.length().to_uint64())
      for t in tbls {
        acc = hash_table(acc, t, keys_seen)
      }
      acc
    }
    TString(s) => hash_str(fnv_mix(h, 14UL), s)
    TInt(n) => fnv_mix(fnv_mix(h, 15UL), n.reinterpret_as_uint64())
    TFloat(s) => hash_str(fnv_mix(h, 16UL), s)
    TBool(b) => fnv_mix(h, if b { 17UL } else { 18UL })
    TDateTime(s) => hash_str(fnv_mix(h, 19UL), s)
  }
}

///|
fn build_toml_corpus() -> Array[TomlCase] {
  let cargo_toml =
    #|[package]
    #|name = "wasm-runtime-core"
    #|version = "0.9.4"
    #|edition = "2024"
    #|authors = ["Alice <alice@example.org>", "Bob"]
    #|description = """
    #|Multi-line \
    #|  TOML description with "quotes" and \u03BB!"""
    #|
    #|[profile.release]
    #|opt-level = 3
    #|lto = "fat"
    #|codegen-units = 1
    #|debug = false
    #|
    #|[dependencies.serde]
    #|version = "1.0.210"
    #|features = ["derive", "alloc"]
    #|
    #|[[bin]]
    #|name = "glorp-cli"
    #|path = 'src\bin\cli.rs'
    #|test = true
    #|
    #|[[bin]]
    #|name = "glorp-bench"
    #|path = "src/bin/bench.rs"
    #|required-features = ["simd", "gc"]
    #|
    #|[workspace.metadata.telemetry]
    #|endpoint.url = "https://metrics.example.org/v1"
    #|endpoint.timeout_ms = 2_500
    #|hex_mask = 0xDEAD_BEEF
    #|oct_mode = 0o755
    #|bin_flags = 0b1010_0101
    #|threshold = -1.25e-4
    #|created_at = 2026-12-18T20:15:00Z
    #|local_dt = 2026-12-18 20:15:00
    #|inline_cfg = { retries = 3, backoff = { base_ms = 50, max_ms = 2000 } }
  let traefik_toml =
    #|[entryPoints.web]
    #|address = ":80"
    #|[entryPoints.web.http.redirections.entryPoint]
    #|to = "websecure"
    #|scheme = "https"
    #|
    #|[[http.routers.api.middlewares]]
    #|rateLimit = { average = 100, burst = 50 }
    #|
    #|[tls.options.default]
    #|minVersion = "VersionTLS13"
    #|sniStrict = true
    #|cipherSuites = ['TLS_AES_256_GCM_SHA384', 'TLS_CHACHA20_POLY1305_SHA256']
  let err_dup_key =
    #|[server]
    #|port = 8080
    #|host = "127.0.0.1"
    #|port = 9090
  let err_redef_table =
    #|[a.b]
    #|x = 1
    #|[a]
    #|y = 2
    #|[a]
    #|z = 3
  let err_closed_inline =
    #|point = { x = 1, y = 2 }
    #|point.z = 3
  let err_bad_escape =
    #|title = "hello"
    #|bad = "invalid \q escape"
  let err_bad_num =
    #|count = 100
    #|bad_hex = 0x12__34
  let err_unterm =
    #|ok = true
    #|broken = "unclosed string
    #|next = false
  [
    { src: cargo_toml, expect_err: 0, expect_line: 0 },
    { src: traefik_toml, expect_err: 0, expect_line: 0 },
    { src: err_dup_key, expect_err: 1, expect_line: 4 },
    { src: err_redef_table, expect_err: 2, expect_line: 5 },
    { src: err_closed_inline, expect_err: 3, expect_line: 2 },
    { src: err_bad_escape, expect_err: 4, expect_line: 2 },
    { src: err_bad_num, expect_err: 5, expect_line: 2 },
    { src: err_unterm, expect_err: 6, expect_line: 2 },
  ]
}

///|
pub fn benchmark() -> UInt64 {
  let corpus = build_toml_corpus()
  let keys_seen : @hashset.HashSet[String] = @hashset.HashSet::new()
  let mut acc = 14695981039346656037UL

  for round = 0; round < 20; round = round + 1 {
    for i = 0; i < corpus.length(); i = i + 1 {
      let tc = corpus[i]
      let mut got_err = 0
      let mut got_line = 0
      let mut got_col = 0
      try {
        let p = TomlParser::new(tc.src)
        let tbl = p.parse_document()
        acc = hash_table(acc, tbl, keys_seen)
      } catch {
        DuplicateKey(_, l, c) => {
          got_err = 1
          got_line = l
          got_col = c
        }
        TableRedefinition(_, l, c) => {
          got_err = 2
          got_line = l
          got_col = c
        }
        ClosedInlineTable(_, l, c) => {
          got_err = 3
          got_line = l
          got_col = c
        }
        InvalidEscape(_, l, c) => {
          got_err = 4
          got_line = l
          got_col = c
        }
        InvalidNumber(_, l, c) => {
          got_err = 5
          got_line = l
          got_col = c
        }
        UnterminatedString(_, l, c) => {
          got_err = 6
          got_line = l
          got_col = c
        }
        InvalidDateTime(_, l, c) => {
          got_err = 7
          got_line = l
          got_col = c
        }
        SyntaxError(_, l, c) => {
          got_err = 8
          got_line = l
          got_col = c
        }
      }
      if got_err != tc.expect_err {
        return 0xDEAD00000000UL | (i.to_uint64() << 16) | (got_err.to_uint64() << 8) | got_line.to_uint64()
      }
      if tc.expect_line != 0 && got_line != tc.expect_line {
        return 0xBEEF00000000UL | (i.to_uint64() << 16) | got_line.to_uint64()
      }
      acc = fnv_mix(acc, (got_err * 10000 + got_line * 100 + got_col).to_uint64())
    }
  }
  fnv_mix(acc, keys_seen.length().to_uint64())
}
