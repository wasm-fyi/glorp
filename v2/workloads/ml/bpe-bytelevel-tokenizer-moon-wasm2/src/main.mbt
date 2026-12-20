// ============================================================================
// Exported Benchmark Entrypoint: Byte-Level BPE Tokenizer + UTF-8 Round-Trip
// ============================================================================

fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn fnv_mix_int(h : UInt64, v : Int) -> UInt64 {
  fnv_mix(h, v.to_uint64())
}

pub fn benchmark() -> UInt64 {
  let train_corpus = build_train_corpus()
  let eval_corpus = build_eval_corpus()
  let tok = train_bpe(train_corpus, 180)

  let mut hash = 14695981039346656037UL
  hash = fnv_mix_int(hash, tok.vocab_unicode.length())
  hash = fnv_mix_int(hash, tok.merges.length())

  for round = 0; round < 2; round = round + 1 {
    for i = 0; i < eval_corpus.length(); i = i + 1 {
      let orig = eval_corpus[i]
      let orig_bytes = string_to_utf8_bytes(orig)
      let ids = tok.encode(orig)
      let decoded = tok.decode(ids)
      if decoded != orig {
        abort("lossless BPE UTF-8 round-trip failed")
      }
      let dec_bytes = string_to_utf8_bytes(decoded)
      if dec_bytes.length() != orig_bytes.length() {
        abort("decoded byte length mismatch")
      }
      hash = fnv_mix_int(hash, orig_bytes.length())
      hash = fnv_mix_int(hash, ids.length())
      for k = 0; k < ids.length(); k = k + 1 {
        hash = fnv_mix_int(hash, ids[k])
      }
    }
  }

  hash
}
