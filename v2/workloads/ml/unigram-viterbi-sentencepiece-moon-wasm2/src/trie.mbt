// ============================================================================
// Double-Array Trie (DAT) & Unigram Subword Vocabulary Construction
// ============================================================================

pub struct VocabPiece {
  bytes : Array[Int]
  mut score : Double
  is_byte_fallback : Bool
}

pub struct DoubleArrayTrie {
  base : Array[Int]
  check : Array[Int]
  term_id : Array[Int]
  vocab : Array[VocabPiece]
}

pub fn string_to_utf8_ints(s : String) -> Array[Int] {
  let out : Array[Int] = []
  for ch in s {
    let cp = ch.to_int()
    if cp < 0x80 {
      out.push(cp)
    } else if cp < 0x800 {
      out.push(0xC0 | (cp >> 6))
      out.push(0x80 | (cp & 0x3F))
    } else if cp < 0x10000 {
      out.push(0xE0 | (cp >> 12))
      out.push(0x80 | ((cp >> 6) & 0x3F))
      out.push(0x80 | (cp & 0x3F))
    } else {
      out.push(0xF0 | (cp >> 18))
      out.push(0x80 | ((cp >> 12) & 0x3F))
      out.push(0x80 | ((cp >> 6) & 0x3F))
      out.push(0x80 | (cp & 0x3F))
    }
  }
  out
}

pub fn utf8_ints_to_string(bytes : Array[Int]) -> String {
  let buf = StringBuilder()
  let n = bytes.length()
  let mut i = 0
  while i < n {
    let b0 = bytes[i] & 0xFF
    if b0 < 0x80 {
      buf.write_char(b0.unsafe_to_char())
      i = i + 1
    } else if (b0 & 0xE0) == 0xC0 && i + 1 < n {
      let cp = ((b0 & 0x1F) << 6) | (bytes[i + 1] & 0x3F)
      buf.write_char(cp.unsafe_to_char())
      i = i + 2
    } else if (b0 & 0xF0) == 0xE0 && i + 2 < n {
      let cp = ((b0 & 0x0F) << 12) |
        ((bytes[i + 1] & 0x3F) << 6) |
        (bytes[i + 2] & 0x3F)
      buf.write_char(cp.unsafe_to_char())
      i = i + 3
    } else if i + 3 < n {
      let cp = ((b0 & 0x07) << 18) |
        ((bytes[i + 1] & 0x3F) << 12) |
        ((bytes[i + 2] & 0x3F) << 6) |
        (bytes[i + 3] & 0x3F)
      buf.write_char(cp.unsafe_to_char())
      i = i + 4
    } else {
      i = i + 1
    }
  }
  buf.to_string()
}

/// Normalizes input text with SentencePiece metaspace `▁` (U+2581) prefix & space replacement.
pub fn normalize_metaspace(text : String) -> Array[Int] {
  let out : Array[Int] = [0xE2, 0x96, 0x81]
  for ch in text {
    let cp = ch.to_int()
    if cp == 32 {
      out.push(0xE2)
      out.push(0x96)
      out.push(0x81)
    } else if cp < 0x80 {
      out.push(cp)
    } else if cp < 0x800 {
      out.push(0xC0 | (cp >> 6))
      out.push(0x80 | (cp & 0x3F))
    } else {
      out.push(0xE0 | (cp >> 12))
      out.push(0x80 | ((cp >> 6) & 0x3F))
      out.push(0x80 | (cp & 0x3F))
    }
  }
  out
}

/// Denormalizes metaspace bytes back to original UTF-8 text.
pub fn denormalize_metaspace(bytes : Array[Int]) -> String {
  let out : Array[Int] = []
  let n = bytes.length()
  let mut i = 0
  let mut first = true
  while i < n {
    if i + 2 < n && bytes[i] == 0xE2 && bytes[i + 1] == 0x96 && bytes[i + 2] == 0x81 {
      if !first {
        out.push(32)
      }
      first = false
      i = i + 3
    } else {
      first = false
      out.push(bytes[i])
      i = i + 1
    }
  }
  utf8_ints_to_string(out)
}

/// Builds a rich SentencePiece Unigram vocabulary with byte fallbacks + ~260 subword pieces.
pub fn build_unigram_vocab() -> Array[VocabPiece] {
  let vocab : Array[VocabPiece] = []

  // IDs 0..255: SentencePiece byte-fallback pieces with low unigram prior
  for b = 0; b < 256; b = b + 1 {
    vocab.push({ bytes: [b], score: -14.5, is_byte_fallback: true })
  }

  // Metaspace single-character and common punctuation pieces
  let common_words : Array[(String, Double)] = [
    ("\u{2581}", -2.4),
    ("\u{2581}the", -2.8),
    ("\u{2581}and", -3.3),
    ("\u{2581}of", -3.1),
    ("\u{2581}to", -3.2),
    ("\u{2581}in", -3.4),
    ("\u{2581}is", -3.6),
    ("\u{2581}for", -3.7),
    ("\u{2581}with", -3.9),
    ("\u{2581}that", -4.0),
    ("\u{2581}this", -4.1),
    ("\u{2581}from", -4.3),
    ("\u{2581}model", -4.4),
    ("\u{2581}models", -5.0),
    ("\u{2581}token", -4.5),
    ("\u{2581}tokens", -4.9),
    ("\u{2581}tokenize", -5.6),
    ("\u{2581}tokenizer", -5.2),
    ("\u{2581}subword", -5.1),
    ("\u{2581}subwords", -5.8),
    ("\u{2581}unigram", -5.3),
    ("\u{2581}viterbi", -5.4),
    ("\u{2581}lattice", -5.5),
    ("\u{2581}sentence", -5.1),
    ("\u{2581}piece", -5.3),
    ("\u{2581}prob", -5.2),
    ("\u{2581}probability", -5.6),
    ("\u{2581}log", -4.8),
    ("\u{2581}score", -4.9),
    ("\u{2581}scores", -5.4),
    ("\u{2581}trie", -5.2),
    ("\u{2581}double", -5.1),
    ("\u{2581}array", -4.9),
    ("\u{2581}beam", -5.3),
    ("\u{2581}search", -5.0),
    ("\u{2581}decode", -5.1),
    ("\u{2581}encode", -5.1),
    ("\u{2581}neural", -5.2),
    ("\u{2581}network", -5.1),
    ("\u{2581}transform", -5.4),
    ("\u{2581}transformer", -5.2),
    ("\u{2581}attention", -5.1),
    ("\u{2581}layer", -4.9),
    ("\u{2581}layers", -5.3),
    ("\u{2581}norm", -5.2),
    ("\u{2581}weight", -5.1),
    ("\u{2581}weights", -5.4),
    ("\u{2581}matrix", -5.2),
    ("\u{2581}vector", -5.0),
    ("\u{2581}vectors", -5.4),
    ("\u{2581}gradient", -5.3),
    ("\u{2581}loss", -5.0),
    ("\u{2581}train", -5.1),
    ("\u{2581}training", -5.3),
    ("\u{2581}infer", -5.6),
    ("\u{2581}inference", -5.2),
    ("\u{2581}wasm", -4.9),
    ("\u{2581}webassembly", -5.5),
    ("\u{2581}memory", -5.0),
    ("\u{2581}dynamic", -5.3),
    ("\u{2581}program", -5.4),
    ("\u{2581}programming", -5.7),
    ("\u{2581}compute", -5.2),
    ("\u{2581}computes", -5.6),
    ("\u{2581}optimal", -5.3),
    ("\u{2581}sequence", -5.2),
    ("\u{2581}path", -4.9),
    ("\u{2581}back", -5.0),
    ("\u{2581}pointer", -5.4),
    ("\u{2581}regular", -5.5),
    ("\u{2581}sample", -5.2),
    ("\u{2581}language", -5.1),
    ("\u{2581}prefix", -5.3),
    ("\u{2581}suffix", -5.5),
    ("\u{2581}vocab", -5.4),
    ("\u{2581}vocabulary", -5.7),
    ("\u{2581}corpus", -5.5),
    ("\u{2581}expect", -5.4),
    ("\u{2581}expected", -5.6),
    ("\u{2581}count", -5.1),
    ("\u{2581}counts", -5.5),
    ("\u{2581}max", -4.9),
    ("\u{2581}min", -5.0),
    ("\u{2581}sum", -4.9),
    ("\u{2581}over", -4.8),
    ("\u{2581}under", -5.0),
    ("\u{2581}using", -4.8),
    ("\u{2581}exact", -5.3),
    ("\u{2581}fast", -5.1),
    ("\u{2581}state", -4.9),
    ("\u{2581}step", -5.1),
    ("\u{2581}a", -3.9),
    ("\u{2581}an", -4.3),
    ("\u{2581}as", -4.4),
    ("\u{2581}at", -4.5),
    ("\u{2581}be", -4.6),
    ("\u{2581}by", -4.4),
    ("\u{2581}de", -5.2),
    ("\u{2581}en", -5.2),
    ("\u{2581}re", -5.1),
    ("\u{2581}un", -5.3),
    ("\u{2581}pre", -5.2),
    ("\u{2581}sub", -5.2),
    ("\u{2581}con", -5.2),
    ("\u{2581}pro", -5.3),
    ("\u{2581}com", -5.3),
    ("tion", -4.4),
    ("ation", -4.8),
    ("ization", -5.4),
    ("izing", -5.5),
    ("ing", -4.1),
    ("ed", -4.3),
    ("er", -4.4),
    ("ers", -4.9),
    ("es", -4.5),
    ("ly", -4.6),
    ("al", -4.6),
    ("ity", -5.0),
    ("ment", -5.1),
    ("ness", -5.3),
    ("able", -5.2),
    ("ible", -5.5),
    ("ize", -5.3),
    ("izer", -5.4),
    ("th", -4.3),
    ("he", -4.4),
    ("in", -4.2),
    ("en", -4.4),
    ("on", -4.3),
    ("an", -4.3),
    ("re", -4.3),
    ("at", -4.4),
    ("or", -4.5),
    ("ar", -4.6),
    ("st", -4.5),
    ("nd", -4.6),
    ("nt", -4.6),
    ("es", -4.5),
    ("is", -4.6),
    ("it", -4.6),
    ("te", -4.6),
    ("ti", -4.7),
    ("to", -4.6),
    ("le", -4.7),
    ("al", -4.6),
    ("se", -4.7),
    ("co", -4.8),
    ("de", -4.8),
    ("ma", -4.9),
    ("me", -4.8),
    ("mo", -4.9),
    ("tr", -4.9),
    ("pr", -4.9),
    ("ch", -4.9),
    ("sh", -5.0),
    ("qu", -5.2),
    ("tok", -5.1),
    ("vit", -5.3),
    ("lat", -5.2),
    ("uni", -5.1),
    ("gram", -5.2),
    ("prob", -5.1),
    ("comp", -5.2),
    ("vec", -5.2),
    ("mat", -5.2),
    ("seq", -5.3),
    ("mod", -5.2),
    ("net", -5.2),
    ("lay", -5.2),
    ("norm", -5.3),
    ("grad", -5.3),
    ("log", -5.0),
    ("exp", -5.1),
    ("max", -5.0),
    ("min", -5.0),
    ("idx", -5.4),
    ("ptr", -5.4),
    ("len", -5.2),
    ("val", -5.2),
    ("key", -5.2),
    ("buf", -5.4),
    ("arr", -5.4),
    ("trie", -5.3),
    ("a", -5.8),
    ("b", -6.3),
    ("c", -6.0),
    ("d", -6.0),
    ("e", -5.6),
    ("f", -6.2),
    ("g", -6.2),
    ("h", -6.0),
    ("i", -5.8),
    ("j", -6.8),
    ("k", -6.5),
    ("l", -5.9),
    ("m", -6.1),
    ("n", -5.8),
    ("o", -5.8),
    ("p", -6.1),
    ("q", -7.0),
    ("r", -5.8),
    ("s", -5.8),
    ("t", -5.7),
    ("u", -6.1),
    ("v", -6.5),
    ("w", -6.3),
    ("x", -6.7),
    ("y", -6.3),
    ("z", -7.0),
    (".", -5.0),
    (",", -5.1),
    (":", -5.6),
    (";", -5.8),
    ("-", -5.4),
    ("_", -5.6),
    ("(", -5.7),
    (")", -5.7),
    ("[", -5.9),
    ("]", -5.9),
    ("/", -5.8),
    ("=", -5.8),
    ("0", -5.9),
    ("1", -5.8),
    ("2", -5.9),
    ("3", -6.0),
    ("4", -6.0),
    ("5", -6.0),
    ("6", -6.1),
    ("7", -6.1),
    ("8", -6.1),
    ("9", -6.1),
  ]

  for i = 0; i < common_words.length(); i = i + 1 {
    let (piece, sc) = common_words[i]
    vocab.push({
      bytes: string_to_utf8_ints(piece),
      score: sc,
      is_byte_fallback: false,
    })
  }
  vocab
}

// Temporary builder trie node used only to construct the Double-Array Trie
priv struct BuildNode {
  children : Array[(Int, Int)] // (byte_val, child_node_idx)
  mut term_id : Int
}

fn ensure_capacity(dat : DoubleArrayTrie, min_size : Int) -> Unit {
  while dat.base.length() <= min_size {
    dat.base.push(0)
    dat.check.push(-1)
    dat.term_id.push(-1)
  }
}

fn find_free_base(dat : DoubleArrayTrie, edges : Array[(Int, Int)], start_hint : Int) -> Int {
  let mut b = if start_hint < 1 { 1 } else { start_hint }
  while true {
    ensure_capacity(dat, b + 260)
    let mut ok = true
    for i = 0; i < edges.length(); i = i + 1 {
      let (ch, _) = edges[i]
      let target = b + ch + 1
      if dat.check[target] != -1 {
        ok = false
        break
      }
    }
    if ok {
      return b
    }
    b = b + 1
  }
  b
}

/// Compiles the sorted/arbitrary vocabulary into a compact Double-Array Trie.
pub fn build_double_array_trie(vocab : Array[VocabPiece]) -> DoubleArrayTrie {
  let nodes : Array[BuildNode] = [{ children: [], term_id: -1 }]

  for id = 0; id < vocab.length(); id = id + 1 {
    let piece = vocab[id].bytes
    let mut cur = 0
    for j = 0; j < piece.length(); j = j + 1 {
      let b = piece[j] & 0xFF
      let mut found = -1
      let chs = nodes[cur].children
      for k = 0; k < chs.length(); k = k + 1 {
        let (eb, e_node) = chs[k]
        if eb == b {
          found = e_node
          break
        }
      }
      if found == -1 {
        let next_id = nodes.length()
        nodes.push({ children: [], term_id: -1 })
        nodes[cur].children.push((b, next_id))
        cur = next_id
      } else {
        cur = found
      }
    }
    // Prefer higher-ID non-fallback pieces if identical bytes exist
    if nodes[cur].term_id == -1 || !vocab[id].is_byte_fallback {
      nodes[cur].term_id = id
    }
  }

  let dat : DoubleArrayTrie = {
    base: Array::make(1024, 0),
    check: Array::make(1024, -1),
    term_id: Array::make(1024, -1),
    vocab,
  }
  dat.check[0] = 0

  // BFS construction of Double-Array Trie transitions
  let queue_node : Array[Int] = [0]
  let queue_dat : Array[Int] = [0]
  let mut head = 0
  let mut hint = 1

  while head < queue_node.length() {
    let bn = queue_node[head]
    let ds = queue_dat[head]
    head = head + 1

    dat.term_id[ds] = nodes[bn].term_id
    let edges = nodes[bn].children
    if edges.length() == 0 {
      dat.base[ds] = 0
      continue
    }

    let b = find_free_base(dat, edges, hint)
    dat.base[ds] = b
    if b > hint + 16 {
      hint = b - 8
    }

    for i = 0; i < edges.length(); i = i + 1 {
      let (ch, child_bn) = edges[i]
      let target = b + ch + 1
      dat.check[target] = ds
      queue_node.push(child_bn)
      queue_dat.push(target)
    }
  }

  dat
}

/// Walks the Double-Array Trie starting at `start` in `bytes` and appends
/// matching `(end_pos, token_id)` pairs into `matches`.
pub fn dat_common_prefix_search(
  dat : DoubleArrayTrie,
  bytes : Array[Int],
  start : Int,
  matches : Array[(Int, Int)],
) -> Unit {
  matches.clear()
  let n = bytes.length()
  let mut state = 0
  for pos = start; pos < n; pos = pos + 1 {
    let b = dat.base[state]
    if b <= 0 {
      break
    }
    let ch = bytes[pos] & 0xFF
    let next = b + ch + 1
    if next >= dat.check.length() || dat.check[next] != state {
      break
    }
    state = next
    let tid = dat.term_id[state]
    if tid >= 0 {
      matches.push((pos + 1, tid))
    }
  }
}
