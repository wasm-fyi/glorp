fn fnv1a64(h_in : UInt64, v : Int) -> UInt64 {
  let mut h = h_in
  h = (h ^ v.to_uint64()) * 1099511628211UL
  h
}

fn lex_and_hash(src : Bytes, h_in : UInt64) -> (UInt64, Int, Int, Int) {
  let end = src.length()
  let mut pos = 0
  let mut line = 1
  let mut count = 0
  let mut errors = 0
  let mut h = h_in

  while true {
    let (tag, start, len, tok_line) = next_token(src, pos, end, line)
    if tag == tok_eof {
      line = tok_line
      break
    }
    if tag == tok_error {
      errors = errors + 1
    }
    count = count + 1
    h = fnv1a64(h, tag)
    h = fnv1a64(h, start)
    h = fnv1a64(h, len)
    h = fnv1a64(h, tok_line)
    pos = start + len
    line = tok_line
  }
  (h, count, errors, line)
}

fn verify_kat() -> Bool {
  let kat = build_kat_source()
  let end = kat.length()
  let mut pos = 0
  let mut line = 1

  // First token after nested comment on line 1 must be `fn` (tok_kw) on line 2
  let (t0, s0, l0, ln0) = next_token(kat, pos, end, line)
  if t0 != tok_kw || l0 != 2 || ln0 != 2 {
    return false
  }
  pos = s0 + l0
  line = ln0

  // Next: `demo` (tok_ident)
  let (t1, _s1, l1, ln1) = next_token(kat, pos, end, line)
  if t1 != tok_ident || l1 != 4 || ln1 != 2 {
    return false
  }

  let (h1, cnt1, err1, lines1) = lex_and_hash(kat, 14695981039346656037UL)
  if err1 != 0 || cnt1 < 35 || lines1 != 11 || h1 == 0UL {
    return false
  }

  // Error KAT: unterminated string and invalid `0x` literal must produce 2 tok_error tokens
  let ekat = build_error_kat_source()
  let (_, cnt2, err2, _) = lex_and_hash(ekat, 14695981039346656037UL)
  if err2 != 2 || cnt2 < 8 {
    return false
  }
  true
}

pub fn benchmark() -> UInt64 {
  if !verify_kat() {
    return 0xDEAD0001UL
  }

  let mut h = 14695981039346656037UL
  let corpus = build_large_corpus(64)

  // Run 4 full multi-value token-stream passes across the ~20KB corpus
  for pass = 0; pass < 4; pass = pass + 1 {
    let (nh, cnt, errs, lines) = lex_and_hash(corpus, h)
    if errs != 0 || cnt < 4000 || lines < 1200 {
      return 0xDEAD0002UL
    }
    h = fnv1a64(nh, cnt)
    h = fnv1a64(h, lines)
  }
  h
}
