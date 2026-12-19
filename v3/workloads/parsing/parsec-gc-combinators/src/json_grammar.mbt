///|
pub enum JVal {
  JNull
  JBool(Bool)
  JNum(Int64, Int)
  JStr(String)
  JArr(Array[JVal])
  JObj(Array[(String, JVal)])
}

///|
pub fn json_parser() -> Parser[JVal] {
  let rec_json = delay_p(fn() { json_parser() })

  let jnull = map(sym("null"), fn(_) { JNull })
  let jtrue = map(sym("true"), fn(_) { JBool(true) })
  let jfalse = map(sym("false"), fn(_) { JBool(false) })
  let jstr = map(quoted_str_p(), fn(s) { JStr(s) })

  let jnum = lexeme(
    bind(int_lit_p(), fn(whole) {
      map(
        optional_p(seq_right(char_p('.'), take_while1(is_digit_ch, "frac"))),
        fn(frac) {
          let fcode = match frac {
            None => 0
            Some(s) => s.length()
          }
          JNum(whole, fcode)
        },
      )
    }),
  )

  let jarr = map(
    between(sym("["), sym("]"), sep_by(rec_json, sym(","))),
    fn(xs) { JArr(xs) },
  )

  let pair = bind(quoted_str_p(), fn(k) {
    seq_right(sym(":"), map(rec_json, fn(v) { (k, v) }))
  })

  let jobj = map(
    between(sym("{"), sym("}"), sep_by(pair, sym(","))),
    fn(kvs) { JObj(kvs) },
  )

  choice([jobj, jarr, jstr, jtrue, jfalse, jnull, jnum])
}

///|
pub fn parse_json_doc(src : String) -> ParseResult[JVal] {
  let full = seq_right(skip_ws(), seq_left(json_parser(), eof_p()))
  full.parse(src)
}

///|
pub fn hash_jval(v : JVal, h : UInt64) -> UInt64 {
  fn mix(a : UInt64, b : UInt64) -> UInt64 {
    let mut x = (a ^ b) * 0x9e3779b97f4a7c15UL
    x = x ^ (x >> 30)
    x * 0xbf58476d1ce4e5b9UL
  }
  fn hstr(s : String) -> UInt64 {
    let mut z = 14695981039346656037UL
    for i = 0; i < s.length(); i = i + 1 {
      z = (z ^ s[i].to_uint64()) * 1099511628211UL
    }
    z
  }
  match v {
    JNull => mix(h, 0x101UL)
    JBool(b) => mix(h, if b { 0x201UL } else { 0x200UL })
    JNum(n, fc) => mix(h, n.reinterpret_as_uint64() ^ (fc.to_uint64() << 32))
    JStr(s) => mix(h, 0x300UL ^ hstr(s))
    JArr(xs) => {
      let mut acc = mix(h, 0x400UL + xs.length().to_uint64())
      for i = 0; i < xs.length(); i = i + 1 {
        acc = hash_jval(xs[i], acc)
      }
      acc
    }
    JObj(kvs) => {
      let mut acc = mix(h, 0x500UL + kvs.length().to_uint64())
      for i = 0; i < kvs.length(); i = i + 1 {
        acc = mix(acc, hstr(kvs[i].0))
        acc = hash_jval(kvs[i].1, acc)
      }
      acc
    }
  }
}
