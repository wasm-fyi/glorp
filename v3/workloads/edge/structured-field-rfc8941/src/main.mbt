// Benchmark Entrypoint: RFC 8941 HTTP Structured Field Values Strict Parser & Canonicalizer

priv enum FieldKind {
  KindItem
  KindList
  KindDict
}

priv struct HeaderCase {
  kind : FieldKind
  raw : String
  expect_err : Bool
}

fn build_cases() -> Array[HeaderCase] {
  [
    // Valid RFC 8941 headers (Priority, Signature-Input, Signature, Cache/CDN, DPoP, etc.)
    { kind: KindDict, raw: "u=3, i=?1", expect_err: false },
    { kind: KindDict, raw: "u=0, i=?0, k=?1;tag=\"edge\";prio=1.500", expect_err: false },
    {
      kind: KindDict,
      raw: "sig1=(\"@method\" \"@authority\" \"@path\" \"content-digest\");created=1734560000;keyid=\"ed25519-pop-01\";alg=\"ed25519\";nonce=\"r4nd0m\\\\\\\"ok\\\"\"",
      expect_err: false,
    },
    {
      kind: KindDict,
      raw: "sig1=:MEUCIQDx7v4J9wM0o6f2nN1T4pY2tG+fG0mS9f7r9g==:",
      expect_err: false,
    },
    {
      kind: KindList,
      raw: "(\"gzip\" \"br\" \"zstd\";q=0.950), (\"h3\" \"h2\");alpn;port=443, *token/v1:42;weight=-12.340",
      expect_err: false,
    },
    {
      kind: KindDict,
      raw: "a=1, b=2, a=99;override, *star=(:AQID: :BAUG:);len=2, dec=-0.0, big=999999999999.999",
      expect_err: false,
    },
    { kind: KindItem, raw: "  42;foo=bar;flag=?1;neg=-123.400  ", expect_err: false },
    { kind: KindItem, raw: "\"hello \\\"world\\\\edge\\\"\"", expect_err: false },
    { kind: KindItem, raw: ":c3RydWN0dXJlZC1maWVsZHM=:", expect_err: false },
    {
      kind: KindList,
      raw: "sec-ch-ua-arch;v=\"arm64\", sec-ch-ua-platform;v=\"macOS\", (*wildcard /api/v2);ttl=3600",
      expect_err: false,
    },
    // Strict RFC 8941 negative test cases (must raise SfError)
    { kind: KindItem, raw: "1234567890123456", expect_err: true },       // >15 int digits
    { kind: KindItem, raw: "12.1234", expect_err: true },                // >3 decimal frac digits
    { kind: KindItem, raw: "12.", expect_err: true },                    // trailing dot
    { kind: KindItem, raw: "\"bad\\xescape\"", expect_err: true },       // invalid escape
    { kind: KindItem, raw: ":YWJj=:", expect_err: true },                // invalid base64 length
    { kind: KindDict, raw: "BadKey=1", expect_err: true },               // uppercase key
    { kind: KindList, raw: "(1  , 2)", expect_err: true },               // comma inside inner list
    { kind: KindDict, raw: "a=1,", expect_err: true },                   // trailing comma
    { kind: KindItem, raw: "   ", expect_err: true },                    // empty input
  ]
}

fn fnv1a_bytes(init : UInt64, bs : Bytes) -> UInt64 {
  let mut h = init
  let mut i = 0
  while i < bs.length() {
    h = (h ^ bs[i].to_int().to_uint64()) * 1099511628211UL
    i = i + 1
  }
  h
}

fn parse_by_kind(kind : FieldKind, s : String) -> SfField raise SfError {
  match kind {
    KindItem => parse_sf_item(s)
    KindList => parse_sf_list(s)
    KindDict => parse_sf_dict(s)
  }
}

pub fn benchmark() -> UInt64 {
  let cases = build_cases()
  let mut acc : UInt64 = 14695981039346656037UL
  let mut ok_count = 0
  let mut err_count = 0
  let mut roundtrip_ok = 0

  let mut iter = 0
  while iter < 120 {
    let mut i = 0
    while i < cases.length() {
      let c = cases[i]
      try {
        let ast = parse_by_kind(c.kind, c.raw)
        if !c.expect_err {
          ok_count = ok_count + 1
          // Canonical serialize -> re-parse round-trip verification
          let wire1 = serialize_field(ast)
          acc = fnv1a_bytes(acc, wire1)
          let reparsed = parse_by_kind(c.kind, bytes_to_ascii_string(wire1))
          let wire2 = serialize_field(reparsed)
          if wire1 == wire2 {
            roundtrip_ok = roundtrip_ok + 1
          }
          // Exercise WasmGC typed-function-reference transform on AST
          let scaled = map_field_items(reparsed, fn(it) {
            match it.bare {
              SfInt(v) => { bare: SfInt(v + 1L), params: it.params }
              SfDec(d) => { bare: SfDec(d + 500L), params: it.params }
              _ => it
            }
          })
          let wire3 = serialize_field(scaled)
          acc = fnv1a_bytes(acc, wire3)
        }
      } catch {
        EmptyInput => {
          err_count = err_count + 1
          acc = (acc ^ 0x11UL) * 1099511628211UL
        }
        UnexpectedChar(pos, ch) => {
          err_count = err_count + 1
          acc = (acc ^ (pos.to_uint64() << 8) ^ ch.to_uint64()) * 1099511628211UL
        }
        RangeOverflow(pos) => {
          err_count = err_count + 1
          acc = (acc ^ pos.to_uint64() ^ 0x22UL) * 1099511628211UL
        }
        InvalidDecimal(pos) => {
          err_count = err_count + 1
          acc = (acc ^ pos.to_uint64() ^ 0x33UL) * 1099511628211UL
        }
        InvalidString(pos) => {
          err_count = err_count + 1
          acc = (acc ^ pos.to_uint64() ^ 0x44UL) * 1099511628211UL
        }
        InvalidBase64(pos) => {
          err_count = err_count + 1
          acc = (acc ^ pos.to_uint64() ^ 0x55UL) * 1099511628211UL
        }
        InvalidKey(pos) => {
          err_count = err_count + 1
          acc = (acc ^ pos.to_uint64() ^ 0x66UL) * 1099511628211UL
        }
        TrailingData(pos) => {
          err_count = err_count + 1
          acc = (acc ^ pos.to_uint64() ^ 0x77UL) * 1099511628211UL
        }
      }
      i = i + 1
    }
    iter = iter + 1
  }

  acc = (acc ^ ok_count.to_uint64()) * 1099511628211UL
  acc = (acc ^ err_count.to_uint64()) * 1099511628211UL
  acc = (acc ^ roundtrip_ok.to_uint64()) * 1099511628211UL
  acc
}
