///|
extern "wasm" fn tok_reset() -> Unit = "html5_rt" "tok_reset"

///|
extern "wasm" fn tok_chunk_begin(n : Int, eof : Int) -> Unit = "html5_rt" "tok_chunk_begin"

///|
extern "wasm" fn tok_chunk_set_byte(idx : Int, b : Int) -> Unit = "html5_rt" "tok_chunk_set_byte"

///|
extern "wasm" fn tok_run_chunk() -> Int = "html5_rt" "tok_run_chunk"

///|
extern "wasm" fn tok_get_count() -> Int = "html5_rt" "tok_get_count"

///|
extern "wasm" fn tok_get_kind(idx : Int) -> Int = "html5_rt" "tok_get_kind"

///|
extern "wasm" fn tok_get_digest() -> Int64 = "html5_rt" "tok_get_digest"

///|
fn bench_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
fn tokenize_chunked(doc : String, chunk_size : Int) -> (Int, Int, Int, Int, Int, UInt64) {
  tok_reset()
  let n = doc.length()
  let mut pos = 0
  let mut done = 0
  while pos < n {
    let end = if pos + chunk_size < n { pos + chunk_size } else { n }
    let clen = end - pos
    let is_eof = if end == n { 1 } else { 0 }
    tok_chunk_begin(clen, is_eof)
    for j = 0; j < clen; j = j + 1 {
      tok_chunk_set_byte(j, doc[pos + j].to_int() & 0xFF)
    }
    done = tok_run_chunk()
    pos = end
  }
  if done == 0 {
    tok_chunk_begin(0, 1)
    done = tok_run_chunk()
  }
  let count = tok_get_count()
  let mut doctypes = 0
  let mut start_tags = 0
  let mut end_tags = 0
  let mut comments = 0
  for i = 0; i < count; i = i + 1 {
    let k = tok_get_kind(i)
    match k {
      0 => doctypes += 1
      1 => start_tags += 1
      2 => end_tags += 1
      3 => comments += 1
      _ => ()
    }
  }
  (count, doctypes, start_tags, end_tags, comments, tok_get_digest().reinterpret_as_uint64())
}

///|
pub fn benchmark() -> UInt64 {
  let corpus = build_html5_corpus()
  let chunk_sizes = [7, 13, 29, 64]
  let mut acc = 14695981039346656037UL

  for d = 0; d < corpus.length(); d = d + 1 {
    let doc = corpus[d]
    // Verify chunk-size invariance across all chunk boundaries!
    let (c0, dt0, st0, et0, cm0, dig0) = tokenize_chunked(doc, 4096)
    if dt0 == 0 || st0 < 5 || et0 < 2 {
      return 0xDEAD0001UL | d.to_uint64()
    }
    for cs in chunk_sizes {
      let (c, dt, st, et, cm, dig) = tokenize_chunked(doc, cs)
      if c != c0 || dt != dt0 || st != st0 || et != et0 || cm != cm0 || dig != dig0 {
        return 0xDEAD1000UL | cs.to_uint64()
      }
      acc = bench_mix(acc, dig)
      acc = bench_mix(acc, c.to_uint64())
      acc = bench_mix(acc, st.to_uint64())
      acc = bench_mix(acc, et.to_uint64())
      acc = bench_mix(acc, cm.to_uint64())
    }
  }

  acc
}
