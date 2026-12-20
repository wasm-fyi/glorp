///|
/// Subword Vocabulary, Per-State Bitset Mask Compiler, and Constrained Logit Decoder

pub struct VocabToken {
  id : Int
  text : String
  bytes : FixedArray[Int]
}

pub struct MaskedDecoder {
  dfa : CompiledDfa
  vocab : Array[VocabToken]
  // Flattened [state * vocab_len + token_id] -> next_state (-1 if invalid)
  next_table : FixedArray[Int]
  // Packed 64-bit masks: [state * mask_words + word] -> valid token bitmask
  valid_masks : FixedArray[UInt64]
  mask_words : Int
}

fn make_token(id : Int, text : String) -> VocabToken {
  let n = text.length()
  let bytes = FixedArray::make(n, 0)
  for i = 0; i < n; i = i + 1 {
    bytes[i] = text[i].to_int()
  }
  { id, text, bytes }
}

pub fn build_json_vocab() -> Array[VocabToken] {
  let raw : Array[String] = [
    // 0..15: Structural JSON & whitespace
    "{", "}", "[", "]", ":", ",", "\"", " ",
    "{\"", "\":", "\",", "\"}", "\",\"", "\":\"", "\":[", "\":{",
    // 16..31: Booleans, null, punctuation combos
    "true", "false", "null", "true,", "false,", "null,", "true}", "false}",
    "],", "]}", "}},", "}}", " ", "\", ", "\": ", "},",
    // 32..63: Schema 1 keys & enums
    "action", "params", "query", "limit", "strict", "tags",
    "search", "fetch", "compute", "route",
    "alpha", "beta", "gamma", "delta",
    "\"action\":", "\"params\":", "\"query\":", "\"limit\":",
    "\"strict\":", "\"tags\":", "\"search\"", "\"fetch\"",
    "\"compute\"", "\"route\"", "\"alpha\"", "\"beta\"",
    "\"gamma\"", "\"delta\"", "\",\"alpha", "\",\"beta",
    // 64..95: Schema 2 keys & enums
    "model", "batch", "metrics", "latency", "tokens", "cached", "status",
    "qwen3", "llama4", "gemma3", "mistral", "ok", "warn", "retry",
    "\"model\":", "\"batch\":", "\"metrics\":", "\"latency\":",
    "\"tokens\":", "\"cached\":", "\"status\":", "\"qwen3\"",
    "\"llama4\"", "\"gemma3\"", "\"mistral\"", "\"ok\"",
    "\"warn\"", "\"retry\"", "\",\"gamma", "\",\"delta",
    // 96..127: Schema 3 keys & enums
    "target", "passes", "opt", "verify", "note",
    "wasm32", "wasm64", "wasm-gc",
    "inline", "dce", "gvn", "licm", "simd",
    "\"target\":", "\"passes\":", "\"opt\":", "\"verify\":", "\"note\":",
    "\"wasm32\"", "\"wasm64\"", "\"wasm-gc\"", "\"inline\"",
    "\"dce\"", "\"gvn\"", "\"licm\"", "\"simd\"",
    "\"true\"", "\"false\"", "\"null\"", "10", "25", "42",
    // 128..159: Multi-digit numbers and identifier fragments
    "0", "1", "2", "3", "4", "5", "6", "7", "8", "9",
    "12", "16", "24", "32", "48", "64", "96", "128", "256", "512",
    "wasm", "json", "fsm", "dfa", "vec", "node", "edge", "fast",
    "core", "mem", "ops", "run",
    // 160..191: Single lowercase letters a..z and digits
    "a", "b", "c", "d", "e", "f", "g", "h", "i", "j", "k", "l", "m",
    "n", "o", "p", "q", "r", "s", "t", "u", "v", "w", "x", "y", "z",
    "_", "-", "00", "01", "99", "77",
    // 192..223: Realistic identifier subwords
    "graph", "attn", "norm", "kv", "cache", "lora", "quant", "beam",
    "rank", "head", "tile", "lane", "mask", "gate", "scan", "grid",
    "-v3", "-gc", "_x", "_id", "_01", "_02", "-sim", "-opt",
    "ml", "ai", "nn", "ir", "gc", "simd", "f32", "u64",
    // 224..255: Additional common combos & distractors
    "\":\"", "\":true", "\":false", "\":null", "\":[", "[\"", "\"]", "\"]}",
    ",\"", ",\"params\":", ",\"metrics\":", ",\"passes\":",
    ",\"status\":", ",\"verify\":", ",\"tags\":", ",\"opt\":",
    "invalid", "error", "undefined", "NaN", "///", ";;", "()", "<>",
    "=", "+", "*", "/", "\\", "?", "!", "@",
  ]
  let vocab : Array[VocabToken] = []
  for i = 0; i < raw.length(); i = i + 1 {
    vocab.push(make_token(i, raw[i]))
  }
  vocab
}

fn step_dfa_token(dfa : CompiledDfa, start : Int, tok : VocabToken) -> Int {
  let mut s = start
  let len = tok.bytes.length()
  for i = 0; i < len; i = i + 1 {
    let b = tok.bytes[i]
    if b < 0 || b >= 128 {
      return -1
    }
    s = dfa.states[s].trans[b]
    if s < 0 {
      return -1
    }
  }
  s
}

pub fn compile_masked_decoder(
  dfa : CompiledDfa,
  vocab : Array[VocabToken],
) -> MaskedDecoder {
  let n_states = dfa.states.length()
  let n_vocab = vocab.length()
  let mask_words = (n_vocab + 63) / 64
  let next_table = FixedArray::make(n_states * n_vocab, -1)
  let valid_masks = FixedArray::make(n_states * mask_words, 0UL)

  for s = 0; s < n_states; s = s + 1 {
    for tid = 0; tid < n_vocab; tid = tid + 1 {
      let ns = step_dfa_token(dfa, s, vocab[tid])
      next_table[s * n_vocab + tid] = ns
      if ns >= 0 {
        let word = tid / 64
        let bit = tid % 64
        let idx = s * mask_words + word
        valid_masks[idx] = valid_masks[idx] | (1UL << bit)
      }
    }
  }
  { dfa, vocab, next_table, valid_masks, mask_words }
}

pub fn count_valid_tokens(dec : MaskedDecoder, state : Int) -> Int {
  let mut total = 0
  let base = state * dec.mask_words
  for w = 0; w < dec.mask_words; w = w + 1 {
    let mut bits = dec.valid_masks[base + w]
    while bits != 0UL {
      bits = bits & (bits - 1UL)
      total = total + 1
    }
  }
  total
}

fn fill_synthetic_logits(
  logits : FixedArray[Double],
  n_vocab : Int,
  step : Int,
  state : Int,
  seed : UInt64,
) -> Unit {
  let mut rng = seed ^
    (step.to_uint64() * 0x9e3779b97f4a7c15UL) ^
    (state.to_uint64() * 0xbf58476d1ce4e5b9UL)
  for i = 0; i < n_vocab; i = i + 1 {
    rng = rng ^ (rng >> 12)
    rng = rng ^ (rng << 25)
    rng = rng ^ (rng >> 27)
    let x = rng * 0x2545F4914F6CDD1DUL
    let u = (x & 0xFFFFUL).to_double() / 65535.0
    // Bias slightly toward multi-char structured tokens & periodic peaks
    let bias = if i >= 16 && i < 128 { 1.4 } else { 0.3 }
    let wave = @math.sin((i + step * 7).to_double() * 0.23) * 2.1
    logits[i] = bias + wave + (u - 0.5) * 4.5
  }
}

///|
/// Tail-recursive constrained decoding step returning (final_state, step_count, digest)
fn decode_loop(
  dec : MaskedDecoder,
  logits : FixedArray[Double],
  buf : StringBuilder,
  state : Int,
  step : Int,
  max_steps : Int,
  seed : UInt64,
  digest : UInt64,
) -> (Int, Int, UInt64) {
  if dec.dfa.states[state].is_accept || step >= max_steps {
    return (state, step, digest)
  }
  let n_vocab = dec.vocab.length()
  fill_synthetic_logits(logits, n_vocab, step, state, seed)

  // Apply precompiled DFA bitset mask to logits and find max allowed logit
  let mask_base = state * dec.mask_words
  let mut max_logit = -1.0e18
  let mut best_tid = -1
  for w = 0; w < dec.mask_words; w = w + 1 {
    let word_mask = dec.valid_masks[mask_base + w]
    let base_tid = w * 64
    for b = 0; b < 64; b = b + 1 {
      let tid = base_tid + b
      if tid >= n_vocab {
        break
      }
      if ((word_mask >> b) & 1UL) == 0UL {
        logits[tid] = -1.0e9
      } else {
        // Prefer advancing multi-character tokens slightly when safe, still logit-driven
        let score = logits[tid] + dec.vocab[tid].bytes.length().to_double() * 0.15
        logits[tid] = score
        if score > max_logit {
          max_logit = score
          best_tid = tid
        }
      }
    }
  }
  if best_tid < 0 {
    return (state, step, digest)
  }

  // Compute masked log-sum-exp normalization for exact token log-probability
  let mut sum_exp = 0.0
  for w = 0; w < dec.mask_words; w = w + 1 {
    let word_mask = dec.valid_masks[mask_base + w]
    let base_tid = w * 64
    for b = 0; b < 64; b = b + 1 {
      let tid = base_tid + b
      if tid >= n_vocab {
        break
      }
      if ((word_mask >> b) & 1UL) != 0UL {
        sum_exp = sum_exp + @math.exp(logits[tid] - max_logit)
      }
    }
  }
  let log_prob_q = ((0.0 - @math.ln(sum_exp)) * 10000.0).to_int64()
  let next_s = dec.next_table[state * n_vocab + best_tid]
  let tok = dec.vocab[best_tid]
  buf.write_string(tok.text)

  let valid_cnt = count_valid_tokens(dec, state)
  let mut d = digest
  d = (d ^ best_tid.to_uint64()) * 1099511628211UL
  d = (d ^ next_s.to_uint64()) * 1099511628211UL
  d = (d ^ valid_cnt.to_uint64()) * 1099511628211UL
  d = (d ^ log_prob_q.reinterpret_as_uint64()) * 1099511628211UL

  decode_loop(dec, logits, buf, next_s, step + 1, max_steps, seed, d)
}

pub fn run_constrained_decode(
  dec : MaskedDecoder,
  seed : UInt64,
  max_steps : Int,
) -> (String, Bool, Int, UInt64) {
  let logits = FixedArray::make(dec.vocab.length(), 0.0)
  let buf = StringBuilder(capacity=256)
  let (final_state, steps, digest) = decode_loop(
    dec,
    logits,
    buf,
    dec.dfa.start_state,
    0,
    max_steps,
    seed,
    14695981039346656037UL,
  )
  let accepted = dec.dfa.states[final_state].is_accept
  (buf.to_string(), accepted, steps, digest)
}
