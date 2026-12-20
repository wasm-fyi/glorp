///|
fn bench_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
fn build_valid_json5_corpus() -> Array[String] {
  [
    // 1. Rich JSON5 config with comments, unquoted keys, hex, Infinity/NaN, single quotes, trailing commas
    (
      #|{
      #|  // Top-level service configuration
      #|  serviceName: 'glorp-edge-router',
      #|  $schemaVersion: 0x0003,
      #|  /* Multi-line block comment
      #|     describing network limits and floats */
      #|  limits: {
      #|    maxPayloadBytes: 0x400000,
      #|    timeoutSec: +30.5,
      #|    minRatio: .25,
      #|    wholeNum: 5.,
      #|    sciGain: -1.25e-3,
      #|    upperBound: +Infinity,
      #|    lowerBound: -Infinity,
      #|    sentinel: NaN,
      #|  },
      #|  routes: [
      #|    { path: '/v3/parse', methods: ['GET', 'POST',], weight: 100, },
      #|    { \u0069d: "multiline-\
      #|route", hexEsc: "\x41\x42\x43", enabled: true, extra: null, },
      #|  ],
      #|}
    ),
    // 2. Nested JSON5 arrays & objects with escaped unicode keys and negative hex
    (
      #|/* Manifest file */
      #|{
      #|  _meta: { build: 0XCAFEBABE, negHex: -0x2A, emptyArr: [/* none */], emptyObj: {}, },
      #|  pipelines: [
      #|    ['stage0', +0, -0.0, .125e2, Infinity, -NaN,],
      #|    { $_id: 'x\u0020y', flags: [true, false, null,], },
      #|  ],
      #|}
    ),
  ]
}

///|
fn build_invalid_json5_corpus() -> Array[(String, Int)] {
  [
    // 1 = InvalidIdentifier (unquoted key starting with digit or bad char)
    ("{ 123badKey: 1 }", 1),
    ("{ -foo: 1 }", 1),
    // 2 = UnterminatedComment
    ("{ a: 1 /* never closed }", 2),
    // 3 = UnterminatedString
    ("{ a: 'unterminated\n }", 3),
    // 4 = InvalidNumber
    ("{ a: 0x }", 4),
    ("{ a: 1.5e }", 4),
    // 6 = TrailingGarbage
    ("{ a: 1 } extra", 6),
  ]
}

///|
pub fn benchmark() -> UInt64 {
  let valid_docs = build_valid_json5_corpus()
  let invalid_docs = build_invalid_json5_corpus()
  let mut acc = 14695981039346656037UL

  for round = 0; round < 20; round = round + 1 {
    for i = 0; i < valid_docs.length(); i = i + 1 {
      try {
        let res = parse_json5(valid_docs[i])
        if res.comments == 0 || res.trailing_commas == 0 || res.unquoted_keys == 0 || res.hex_numbers == 0 {
          return 0xDEAD0001UL | i.to_uint64()
        }
        acc = bench_mix(acc, hash_json5_ast(res.ast))
        acc = bench_mix(acc, res.comments.to_uint64())
        acc = bench_mix(acc, res.trailing_commas.to_uint64())
        acc = bench_mix(acc, res.unquoted_keys.to_uint64())
        acc = bench_mix(acc, res.hex_numbers.to_uint64())
      } catch {
        _ => return 0xDEAD1000UL | i.to_uint64()
      }
    }

    for j = 0; j < invalid_docs.length(); j = j + 1 {
      let (src, exp_kind) = invalid_docs[j]
      let mut got_kind = 0
      let mut err_loc = 0
      try {
        let _ = parse_json5(src)
      } catch {
        InvalidIdentifier(l, c) => {
          got_kind = 1
          err_loc = l * 100 + c
        }
        UnterminatedComment(l, c) => {
          got_kind = 2
          err_loc = l * 100 + c
        }
        UnterminatedString(l, c) => {
          got_kind = 3
          err_loc = l * 100 + c
        }
        InvalidNumber(l, c) => {
          got_kind = 4
          err_loc = l * 100 + c
        }
        UnexpectedToken(l, c) => {
          got_kind = 5
          err_loc = l * 100 + c
        }
        TrailingGarbage(l, c) => {
          got_kind = 6
          err_loc = l * 100 + c
        }
        MaxDepthExceeded(l, c) => {
          got_kind = 7
          err_loc = l * 100 + c
        }
      }
      if got_kind != exp_kind {
        return 0xDEAD2000UL | (j.to_uint64() << 8) | got_kind.to_uint64()
      }
      acc = bench_mix(acc, (got_kind * 10000 + err_loc).to_uint64())
    }
  }

  acc
}
