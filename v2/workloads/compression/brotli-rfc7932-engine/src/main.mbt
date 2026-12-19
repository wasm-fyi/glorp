// RFC 7932 Brotli Multi-Metablock Compression & Decompression Benchmark Engine
// Pure core ABI (zero imports), 100% deterministic and idempotent.

fn fnv1a64_byte(h : UInt64, b : Int) -> UInt64 {
  (h ^ b.to_uint64()) * 1099511628211UL
}

fn fnv1a64_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn fnv1a64_arr(h : UInt64, arr : FixedArray[Byte], len : Int) -> UInt64 {
  let mut acc = h
  for i = 0; i < len; i = i + 1 {
    acc = (acc ^ arr[i].to_int().to_uint64()) * 1099511628211UL
  }
  acc
}

fn splitmix64(state : UInt64) -> (UInt64, UInt64) {
  let next = state + 0x9E3779B97F4A7C15UL
  let mut z = next
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL
  z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL
  (next, z ^ (z >> 31))
}

fn append_bytes(dst : FixedArray[Byte], pos : Int, cap : Int, s : Bytes) -> Int {
  let n = s.length()
  let take = if pos + n <= cap { n } else { cap - pos }
  if take > 0 {
    dst.blit_from_bytes(pos, s, 0, take)
  }
  pos + take
}

fn build_english_rfc_corpus(cap : Int) -> (FixedArray[Byte], Int) {
  let phrases : FixedArray[Bytes] = [
    b"The Brotli compressed data format specification defines a general-purpose lossless compression method. ",
    b"This algorithm combines a modern variant of the LZ77 sliding window with Huffman prefix coding and second-order context modeling. ",
    b"Static dictionary words with common English prefixes and suffixes improve compression ratio for web pages, documents, and APIs. ",
    b"Each meta-block contains a header specifying the uncompressed length, block types, context maps, and canonical prefix-code trees. ",
    b"During decoding, backward distances beyond the sliding window index directly into the static dictionary and apply one of 121 word transforms. ",
    b"Canonical prefix codes are transmitted in compact form using either simple trees or run-length encoded code-length alphabets. ",
    b"Literal symbols are predicted using UTF-8, LSB6, MSB6, or Signed context lookup tables mapped across multiple histogram clusters. ",
    b"Distance codes maintain a four-entry ring buffer of recent offsets for high-density structured records and repeating templates.\n",
  ]
  let words : FixedArray[Bytes] = [
    b"compression", b"dictionary", b"transform", b"protocol", b"standard",
    b"document", b"network", b"request", b"response", b"service",
    b"version", b"content", b"browser", b"message", b"section",
    b"example",
  ]
  let buf = FixedArray::make(cap, b'\x00')
  let mut pos = 0
  let mut rng = 0x42524F544C493031UL

  let mut para = 0
  while pos + 256 < cap {
    let (r1s, r1) = splitmix64(rng)
    let (r2s, r2) = splitmix64(r1s)
    rng = r2s
    pos = append_bytes(buf, pos, cap, phrases[(r1 & 7UL).to_int()])
    pos = append_bytes(buf, pos, cap, b"Section ")
    pos = append_bytes(buf, pos, cap, words[((r1 >> 8) & 15UL).to_int()])
    pos = append_bytes(buf, pos, cap, b" and ")
    pos = append_bytes(buf, pos, cap, words[(r2 & 15UL).to_int()])
    pos = append_bytes(buf, pos, cap, b", with ")
    pos = append_bytes(buf, pos, cap, words[((r2 >> 8) & 15UL).to_int()])
    pos = append_bytes(buf, pos, cap, b" from the ")
    pos = append_bytes(buf, pos, cap, words[((r2 >> 16) & 15UL).to_int()])
    if (para & 3) == 0 {
      pos = append_bytes(buf, pos, cap, b". The ")
      pos = append_bytes(buf, pos, cap, words[((r1 >> 16) & 15UL).to_int()])
      pos = append_bytes(buf, pos, cap, b"s are available at https://example.com/docs/brotli.\n")
    } else {
      pos = append_bytes(buf, pos, cap, b" for modern systems.\n")
    }
    para = para + 1
  }
  (buf, pos)
}

fn build_html_json_corpus(cap : Int) -> (FixedArray[Byte], Int) {
  let tags : FixedArray[Bytes] = [
    b"<div class=\"article-card\" data-region=\"us-west\"><h2 class=\"title\">",
    b"<section class=\"panel\" id=\"metrics-panel\"><span class=\"label\">",
    b"<li class=\"nav-item\"><a href=\"https://wasm.example.com/specs/",
    b"<tr class=\"row-even\"><td class=\"col-name\">",
  ]
  let endings : FixedArray[Bytes] = [
    b"</h2><p class=\"summary\">Verified deterministic WebAssembly module.</p></div>\n",
    b"</span><code class=\"value\">{\"status\":\"ok\",\"codec\":\"brotli\"}</code></section>\n",
    b"\">Documentation and Reference Guide</a></li>\n",
    b"</td><td class=\"col-status\">PASSED</td></tr>\n",
  ]
  let names : FixedArray[Bytes] = [
    b"compression", b"validation", b"streaming", b"encoding",
    b"decoding", b"transform", b"dictionary", b"benchmark",
  ]
  let buf = FixedArray::make(cap, b'\x00')
  let mut pos = 0
  let mut rng = 0x42524F544C493032UL
  while pos + 200 < cap {
    let (s1, r1) = splitmix64(rng)
    rng = s1
    let idx = (r1 & 3UL).to_int()
    pos = append_bytes(buf, pos, cap, tags[idx])
    pos = append_bytes(buf, pos, cap, names[((r1 >> 4) & 7UL).to_int()])
    pos = append_bytes(buf, pos, cap, b"-")
    pos = append_bytes(buf, pos, cap, names[((r1 >> 12) & 7UL).to_int()])
    pos = append_bytes(buf, pos, cap, endings[idx])
  }
  (buf, pos)
}

fn build_mixed_binary_corpus(cap : Int) -> (FixedArray[Byte], Int) {
  let buf = FixedArray::make(cap, b'\x00')
  let mut rng = 0x42524F544C493033UL
  let mut pos = 0
  // First 60%: structured repeating binary frames with ASCII headers
  let structured_end = (cap * 3) / 5
  while pos + 48 < structured_end {
    let (s1, r1) = splitmix64(rng)
    rng = s1
    pos = append_bytes(buf, pos, cap, b"FRAME:brotli:")
    let pat = (r1 & 15UL).to_int()
    for k = 0; k < 24 && pos < structured_end; k = k + 1 {
      buf[pos] = ((pat * 17 + (k & 7) * 5) & 255).to_byte()
      pos = pos + 1
    }
    pos = append_bytes(buf, pos, cap, b"\n")
  }
  // Remaining 40%: pseudo-random high-entropy payload (ideal for uncompressed metablock)
  while pos < cap {
    let (s1, r1) = splitmix64(rng)
    rng = s1
    let mut v = r1
    for b = 0; b < 8 && pos < cap; b = b + 1 {
      buf[pos] = (v & 255UL).to_int().to_byte()
      v = v >> 8
      pos = pos + 1
    }
  }
  (buf, pos)
}

fn verify_equal(a : FixedArray[Byte], b : FixedArray[Byte], len : Int) -> Bool {
  for i = 0; i < len; i = i + 1 {
    if a[i] != b[i] {
      return false
    }
  }
  true
}

pub fn benchmark() -> UInt64 {
  let mut hash = 14695981039346656037UL
  let dict_index = DictIndex::build()

  // 1. Corpus A: English RFC prose (20 KiB, 3 compressed metablocks of 7 KiB each)
  let (c1, len1) = build_english_rfc_corpus(20480)
  let e1 = brotli_compress(c1, len1, dict_index, 7168, false)
  let d1 = brotli_decompress(e1.compressed, e1.compressed_len, len1 + 64)
  if !d1.ok || d1.out_len != len1 || !verify_equal(c1, d1.output, len1) {
    return 0xDEAD0001UL
  }
  if e1.dict_matches == 0 || d1.dict_words_decoded == 0 {
    return 0xDEAD0011UL
  }
  hash = fnv1a64_u64(hash, e1.compressed_len.to_uint64())
  hash = fnv1a64_u64(hash, e1.dict_matches.to_uint64())
  hash = fnv1a64_u64(hash, e1.lz77_matches.to_uint64())
  hash = fnv1a64_u64(hash, d1.bulk_copies.to_uint64())
  hash = fnv1a64_arr(hash, e1.compressed, e1.compressed_len)

  // 2. Corpus B: HTML + JSON Web payload (16 KiB, 2 compressed metablocks of 8 KiB each)
  let (c2, len2) = build_html_json_corpus(16384)
  let e2 = brotli_compress(c2, len2, dict_index, 8192, false)
  let d2 = brotli_decompress(e2.compressed, e2.compressed_len, len2 + 64)
  if !d2.ok || d2.out_len != len2 || !verify_equal(c2, d2.output, len2) {
    return 0xDEAD0002UL
  }
  hash = fnv1a64_u64(hash, e2.compressed_len.to_uint64())
  hash = fnv1a64_u64(hash, e2.dict_matches.to_uint64())
  hash = fnv1a64_arr(hash, e2.compressed, e2.compressed_len)

  // 3. Corpus C: Mixed structured + high-entropy binary with uncompressed final metablock
  let (c3, len3) = build_mixed_binary_corpus(12288)
  let e3 = brotli_compress(c3, len3, dict_index, 6144, true)
  let d3 = brotli_decompress(e3.compressed, e3.compressed_len, len3 + 64)
  if !d3.ok || d3.out_len != len3 || !verify_equal(c3, d3.output, len3) {
    return 0xDEAD0003UL
  }
  hash = fnv1a64_u64(hash, e3.compressed_len.to_uint64())
  hash = fnv1a64_arr(hash, e3.compressed, e3.compressed_len)

  // 4. Exhaustive sweep over all 121 RFC 7932 static dictionary word transforms
  let scratch = FixedArray::make(64, b'\x00')
  for tid = 0; tid < NUM_RFC7932_TRANSFORMS; tid = tid + 1 {
    // Pick word length >= 10 so omit_first_9 / omit_last_9 transforms always yield valid words
    let wlen = 10 + (tid % 15)
    let nwords = 1 << dict_size_bits_by_length[wlen]
    let widx = (tid * 37 + 13) & (nwords - 1)
    let written = apply_dict_transform(scratch, 0, wlen, widx, tid)
    hash = fnv1a64_byte(hash, written)
    hash = fnv1a64_arr(hash, scratch, written)
  }

  // 5. Exercise all 4 RFC 7932 literal context modes (LSB6, MSB6, UTF8, SIGNED)
  let mut ctx_acc = 0
  for i = 2; i < 2048 && i < len1; i = i + 1 {
    let p1 = c1[i - 1].to_int()
    let p2 = c1[i - 2].to_int()
    ctx_acc = ctx_acc ^ literal_context_id(i & 3, p1, p2)
  }
  hash = fnv1a64_u64(hash, ctx_acc.to_uint64())

  hash
}
