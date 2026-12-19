// ============================================================================
// Exported Benchmark Entrypoint: SentencePiece Unigram Viterbi Tokenizer
// ============================================================================

fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn quantize_double(v : Double, scale : Double) -> Int64 {
  let s = v * scale
  if s >= 0.0 {
    (s + 0.5).to_int64()
  } else {
    (s - 0.5).to_int64()
  }
}

fn build_corpus() -> Array[String] {
  [
    "sentencepiece unigram tokenizer computes optimal subword segmentation using viterbi dynamic programming.",
    "double array trie enumerates every matching subword prefix in linear time over the utf8 lattice.",
    "forward filtering backward sampling provides subword regularization during neural transformer training.",
    "attention layers and layer norm weights transform input vectors into token probability scores.",
    "webassembly wasm memory models support fast inference for language models and sequence decoding.",
    "expectation maximization updates unigram token log probabilities from marginal lattice counts.",
    "lossless round trip decoding reconstructs the exact original string from subword token ids.",
    "gradient computation over vocabulary pieces minimizes negative log likelihood across the corpus.",
  ]
}

pub fn benchmark() -> UInt64 {
  let vocab = build_unigram_vocab()
  let dat = build_double_array_trie(vocab)
  let corpus = build_corpus()
  let rng = Rng::new(0x554E4947_52414D31UL)
  let buf = @buffer.new(size_hint=512)

  let mut hash = 14695981039346656037UL
  hash = fnv_mix(hash, vocab.length().to_uint64())
  hash = fnv_mix(hash, dat.base.length().to_uint64())

  let expected_counts = Array::make(vocab.length(), 0.0)

  // 1. Viterbi optimal decoding + lossless round-trip + EM E-step + FFBS sampling
  for s_idx = 0; s_idx < corpus.length(); s_idx = s_idx + 1 {
    let orig = corpus[s_idx]
    let norm = normalize_metaspace(orig)

    let (ids, best_logprob) = viterbi_encode(dat, norm)
    let dec_bytes = decode_ids_to_bytes(dat, ids)
    let dec_text = denormalize_metaspace(dec_bytes)
    if dec_text != orig {
      abort("SentencePiece round-trip decode mismatch")
    }

    let z_loglik = em_accumulate_expected_counts(dat, norm, expected_counts)
    let sampled_ids = sample_subword_ffbs(dat, norm, 0.25, rng)
    let samp_text = denormalize_metaspace(decode_ids_to_bytes(dat, sampled_ids))
    if samp_text != orig {
      abort("FFBS sampled round-trip decode mismatch")
    }

    buf.write_int_le(ids.length())
    buf.write_int64_le(quantize_double(best_logprob, 10000.0))
    buf.write_int64_le(quantize_double(z_loglik, 10000.0))

    hash = fnv_mix(hash, ids.length().to_uint64())
    hash = fnv_mix(hash, sampled_ids.length().to_uint64())
    for k = 0; k < ids.length(); k = k + 1 {
      hash = fnv_mix(hash, ids[k].to_uint64())
    }
    for k = 0; k < sampled_ids.length(); k = k + 1 {
      hash = fnv_mix(hash, sampled_ids[k].to_uint64())
    }
  }

  // 2. EM M-step score update + second Viterbi pass
  let mut total_occ = 0.0
  for id = 0; id < vocab.length(); id = id + 1 {
    total_occ = total_occ + expected_counts[id] + 1.0e-4
  }
  let log_tot = @math.ln(total_occ)
  for id = 256; id < vocab.length(); id = id + 1 {
    vocab[id].score = @math.ln(expected_counts[id] + 1.0e-4) - log_tot
  }

  for s_idx = 0; s_idx < corpus.length(); s_idx = s_idx + 1 {
    let norm = normalize_metaspace(corpus[s_idx])
    let (ids2, lp2) = viterbi_encode(dat, norm)
    hash = fnv_mix(hash, ids2.length().to_uint64())
    hash = fnv_mix(hash, quantize_double(lp2, 10000.0).reinterpret_as_uint64())
  }

  let out_bytes = buf.to_bytes()
  for b = 0; b < out_bytes.length(); b = b + 1 {
    hash = fnv_mix(hash, out_bytes[b].to_uint64())
  }

  hash
}
