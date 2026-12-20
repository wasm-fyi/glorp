///|
/// Entrypoint: JSON-Schema DFA Compilation & Bitset Logit-Masking Decoder

fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn hash_str(h : UInt64, s : String) -> UInt64 {
  let mut acc = h
  for i = 0; i < s.length(); i = i + 1 {
    acc = mix64(acc, s[i].to_uint64())
  }
  acc
}

fn hash_json_ast(h : UInt64, j : Json) -> UInt64 {
  match j {
    Null => mix64(h, 0x101UL)
    True => mix64(h, 0x102UL)
    False => mix64(h, 0x103UL)
    Number(n, ..) => mix64(h, (n * 1000.0).to_int64().reinterpret_as_uint64())
    String(s) => hash_str(mix64(h, 0x104UL), s)
    Array(arr) => {
      let mut acc = mix64(h, arr.length().to_uint64())
      for i = 0; i < arr.length(); i = i + 1 {
        acc = hash_json_ast(acc, arr[i])
      }
      acc
    }
    Object(obj) => {
      let mut acc = mix64(h, obj.length().to_uint64())
      obj.each(fn(k, v) {
        acc = hash_str(acc, k)
        acc = hash_json_ast(acc, v)
      })
      acc
    }
  }
}

pub fn benchmark() -> UInt64 {
  let vocab = build_json_vocab()
  let schemas = build_test_schemas()
  let decoders : Array[MaskedDecoder] = []
  let mut digest = 14695981039346656037UL

  for si = 0; si < schemas.length(); si = si + 1 {
    let (name, schema) = schemas[si]
    let dfa = compile_schema_dfa(schema)
    let dec = compile_masked_decoder(dfa, vocab)
    decoders.push(dec)
    digest = hash_str(digest, name)
    digest = mix64(digest, dfa.states.length().to_uint64())
    digest = mix64(digest, count_valid_tokens(dec, dfa.start_state).to_uint64())
  }

  let mut accepted_count = 0
  // Decode 24 constrained JSON payloads across the 3 compiled schemas
  for ep = 0; ep < 24; ep = ep + 1 {
    let dec = decoders[ep % decoders.length()]
    let seed = 0x9e3779b97f4a7c15UL + ep.to_uint64() * 0x517cc1b727220a95UL
    let (json_text, accepted, steps, ep_digest) = run_constrained_decode(dec, seed, 128)
    digest = mix64(digest, ep_digest)
    digest = mix64(digest, steps.to_uint64())
    if !accepted {
      abort("DFA decoder failed to reach accepting JSON state")
    }
    accepted_count = accepted_count + 1
    let parsed = try @json.parse(json_text) catch {
      _ => abort("Constrained JSON output failed @json.parse")
    }
    digest = hash_json_ast(digest, parsed)
  }

  digest = mix64(digest, accepted_count.to_uint64())
  digest
}
