// ============================================================================
// GPT-Style Pre-Tokenizer, BPE Trainer, Lowest-Rank Merger & Decoder
// ============================================================================

priv struct MergeRule {
  rank : Int
  merged_id : Int
}

priv struct BpeTokenizer {
  lut : ByteUnicodeLut
  vocab_unicode : Array[String]
  merges : @hashmap.HashMap[UInt64, MergeRule]
  cache : @hashmap.HashMap[String, Array[Int]]
}

fn pair_key(a : Int, b : Int) -> UInt64 {
  (a.to_uint64() << 32) | (b.to_uint64() & 0xFFFFFFFFUL)
}

fn is_ascii_letter(cp : Int) -> Bool {
  (cp >= 65 && cp <= 90) || (cp >= 97 && cp <= 122) || cp >= 128
}

fn is_ascii_digit(cp : Int) -> Bool {
  cp >= 48 && cp <= 57
}

fn is_space(cp : Int) -> Bool {
  cp == 32 || cp == 9 || cp == 10 || cp == 13
}

fn char_at_cp(cps : Array[Int], idx : Int) -> Int {
  let c = cps[idx]
  if c >= 65 && c <= 90 {
    c + 32
  } else {
    c
  }
}

/// GPT-2 / GPT-4 style pre-tokenizer splitting contractions, words, digits, punctuation, spaces
fn pretokenize(text : String) -> Array[String] {
  let cps : Array[Int] = []
  for ch in text {
    cps.push(ch.to_int())
  }
  let n = cps.length()
  let chunks : Array[String] = []
  let mut i = 0
  while i < n {
    let buf = StringBuilder::new(capacity=16)
    let c = cps[i]
    // Contractions: 's, 't, 'm, 'd, 're, 've, 'll
    if c == 39 && i + 1 < n {
      let c1 = char_at_cp(cps, i + 1)
      if c1 == 115 || c1 == 116 || c1 == 109 || c1 == 100 {
        buf.write_char(cps[i].unsafe_to_char())
        buf.write_char(cps[i + 1].unsafe_to_char())
        chunks.push(buf.to_string())
        i = i + 2
        continue
      }
      if i + 2 < n {
        let c2 = char_at_cp(cps, i + 2)
        if (c1 == 114 && c2 == 101) ||
          (c1 == 118 && c2 == 101) ||
          (c1 == 108 && c2 == 108) {
          buf.write_char(cps[i].unsafe_to_char())
          buf.write_char(cps[i + 1].unsafe_to_char())
          buf.write_char(cps[i + 2].unsafe_to_char())
          chunks.push(buf.to_string())
          i = i + 3
          continue
        }
      }
    }
    // Optional single leading space + letter/unicode run
    if c == 32 && i + 1 < n && is_ascii_letter(cps[i + 1]) {
      buf.write_char(' ')
      i = i + 1
      while i < n && is_ascii_letter(cps[i]) {
        buf.write_char(cps[i].unsafe_to_char())
        i = i + 1
      }
      chunks.push(buf.to_string())
      continue
    }
    if is_ascii_letter(c) {
      while i < n && is_ascii_letter(cps[i]) {
        buf.write_char(cps[i].unsafe_to_char())
        i = i + 1
      }
      chunks.push(buf.to_string())
      continue
    }
    // Optional single leading space + digit run
    if c == 32 && i + 1 < n && is_ascii_digit(cps[i + 1]) {
      buf.write_char(' ')
      i = i + 1
      while i < n && is_ascii_digit(cps[i]) {
        buf.write_char(cps[i].unsafe_to_char())
        i = i + 1
      }
      chunks.push(buf.to_string())
      continue
    }
    if is_ascii_digit(c) {
      while i < n && is_ascii_digit(cps[i]) {
        buf.write_char(cps[i].unsafe_to_char())
        i = i + 1
      }
      chunks.push(buf.to_string())
      continue
    }
    // Whitespace run
    if is_space(c) {
      while i < n && is_space(cps[i]) {
        buf.write_char(cps[i].unsafe_to_char())
        i = i + 1
      }
      chunks.push(buf.to_string())
      continue
    }
    // Optional leading space + punctuation run
    if c == 32 &&
      i + 1 < n &&
      !is_space(cps[i + 1]) &&
      !is_ascii_letter(cps[i + 1]) &&
      !is_ascii_digit(cps[i + 1]) {
      buf.write_char(' ')
      i = i + 1
    }
    while i < n &&
      !is_space(cps[i]) &&
      !is_ascii_letter(cps[i]) &&
      !is_ascii_digit(cps[i]) {
      buf.write_char(cps[i].unsafe_to_char())
      i = i + 1
    }
    chunks.push(buf.to_string())
  }
  chunks
}

fn replace_pair_in_seq(
  seq : Array[Int],
  left : Int,
  right : Int,
  merged : Int,
) -> Array[Int] {
  let out : Array[Int] = []
  let n = seq.length()
  let mut i = 0
  while i < n {
    if i + 1 < n && seq[i] == left && seq[i + 1] == right {
      out.push(merged)
      i = i + 2
    } else {
      out.push(seq[i])
      i = i + 1
    }
  }
  out
}

fn train_bpe(train_texts : Array[String], num_merges : Int) -> BpeTokenizer {
  let lut = ByteUnicodeLut::new()
  let vocab_unicode : Array[String] = []
  for b = 0; b < 256; b = b + 1 {
    vocab_unicode.push(bytes_to_unicode_str(lut, [b]))
  }
  let merges : @hashmap.HashMap[UInt64, MergeRule] = @hashmap.HashMap([], capacity=512)

  // Collect word chunk frequencies
  let chunk_freq : @hashmap.HashMap[String, Int] = @hashmap.HashMap([], capacity=1024)
  let chunk_order : Array[String] = []
  for ti = 0; ti < train_texts.length(); ti = ti + 1 {
    let parts = pretokenize(train_texts[ti])
    for pi = 0; pi < parts.length(); pi = pi + 1 {
      let p = parts[pi]
      match chunk_freq.get(p) {
        Some(cnt) => chunk_freq.set(p, cnt + 1)
        None => {
          chunk_freq.set(p, 1)
          chunk_order.push(p)
        }
      }
    }
  }

  let word_seqs : Array[Array[Int]] = []
  let word_weights : Array[Int] = []
  for i = 0; i < chunk_order.length(); i = i + 1 {
    let p = chunk_order[i]
    word_seqs.push(string_to_utf8_bytes(p))
    word_weights.push(chunk_freq.get(p).unwrap())
  }

  for rank = 0; rank < num_merges; rank = rank + 1 {
    let pair_counts : @hashmap.HashMap[UInt64, Int] = @hashmap.HashMap([], capacity=1024)
    let pair_keys : Array[UInt64] = []
    for wi = 0; wi < word_seqs.length(); wi = wi + 1 {
      let seq = word_seqs[wi]
      let w = word_weights[wi]
      for j = 0; j + 1 < seq.length(); j = j + 1 {
        let k = pair_key(seq[j], seq[j + 1])
        match pair_counts.get(k) {
          Some(c) => pair_counts.set(k, c + w)
          None => {
            pair_counts.set(k, w)
            pair_keys.push(k)
          }
        }
      }
    }
    if pair_keys.length() == 0 {
      break
    }
    let mut best_key = 0UL
    let mut best_cnt = -1
    for i = 0; i < pair_keys.length(); i = i + 1 {
      let k = pair_keys[i]
      let cnt = pair_counts.get(k).unwrap()
      if cnt > best_cnt || (cnt == best_cnt && k < best_key) {
        best_cnt = cnt
        best_key = k
      }
    }
    if best_cnt < 2 {
      break
    }
    let left = (best_key >> 32).to_int()
    let right = (best_key & 0xFFFFFFFFUL).to_int()
    let merged_id = vocab_unicode.length()
    vocab_unicode.push(vocab_unicode[left] + vocab_unicode[right])
    merges.set(best_key, { rank, merged_id })

    for wi = 0; wi < word_seqs.length(); wi = wi + 1 {
      if word_seqs[wi].length() >= 2 {
        word_seqs[wi] = replace_pair_in_seq(word_seqs[wi], left, right, merged_id)
      }
    }
  }

  {
    lut,
    vocab_unicode,
    merges,
    cache: @hashmap.HashMap([], capacity=512),
  }
}

fn encode_chunk(tok : BpeTokenizer, chunk : String) -> Array[Int] {
  match tok.cache.get(chunk) {
    Some(cached) => return cached
    None => ()
  }
  let mut ids = string_to_utf8_bytes(chunk)
  while ids.length() >= 2 {
    let mut best_rank = 1000000000
    let mut best_left = -1
    let mut best_right = -1
    let mut best_merged = -1
    for i = 0; i + 1 < ids.length(); i = i + 1 {
      let a = ids[i]
      let b = ids[i + 1]
      match tok.merges.get(pair_key(a, b)) {
        Some(rule) => {
          if rule.rank < best_rank {
            best_rank = rule.rank
            best_left = a
            best_right = b
            best_merged = rule.merged_id
          }
        }
        None => ()
      }
    }
    if best_merged == -1 {
      break
    }
    ids = replace_pair_in_seq(ids, best_left, best_right, best_merged)
  }
  tok.cache.set(chunk, ids)
  ids
}

fn BpeTokenizer::encode(self : BpeTokenizer, text : String) -> Array[Int] {
  let chunks = pretokenize(text)
  let out : Array[Int] = []
  for i = 0; i < chunks.length(); i = i + 1 {
    let ids = encode_chunk(self, chunks[i])
    for j = 0; j < ids.length(); j = j + 1 {
      out.push(ids[j])
    }
  }
  out
}

fn BpeTokenizer::decode(self : BpeTokenizer, ids : Array[Int]) -> String {
  let raw_bytes : Array[Int] = []
  for i = 0; i < ids.length(); i = i + 1 {
    let sym = self.vocab_unicode[ids[i]]
    let b = unicode_str_to_bytes(self.lut, sym)
    for j = 0; j < b.length(); j = j + 1 {
      raw_bytes.push(b[j])
    }
  }
  utf8_bytes_to_string(raw_bytes)
}
