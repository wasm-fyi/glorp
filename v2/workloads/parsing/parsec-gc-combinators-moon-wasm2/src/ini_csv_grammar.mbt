///|
pub struct IniEntry {
  key : String
  val : String
}

///|
pub struct IniSection {
  name : String
  entries : Array[IniEntry]
}

///|
fn skip_horiz_ws() -> Parser[Unit] {
  {
    run: fn(inp) {
      let mut p = inp.pos
      while p < inp.src.length() && (inp.src[p] == ' ' || inp.src[p] == '\t') {
        p += 1
      }
      Ok((), { src: inp.src, pos: p })
    },
  }
}

///|
fn eol_or_eof() -> Parser[Unit] {
  alt(seq_right(optional_p(char_p('\r')), map(char_p('\n'), fn(_) { () })), eof_p())
}

///|
pub fn ini_parser() -> Parser[Array[IniSection]] {
  let blank_or_comment = seq_right(
    skip_horiz_ws(),
    alt(
      seq_right(
        char_p('#'),
        seq_right(
          many(satisfy(fn(c) { c != '\n' }, "comment")),
          eol_or_eof(),
        ),
      ),
      seq_right(optional_p(char_p('\r')), map(char_p('\n'), fn(_) { () })),
    ),
  )

  let sec_hdr = seq_right(
    many(blank_or_comment),
    seq_right(
      skip_horiz_ws(),
      seq_left(
        between(
          char_p('['),
          char_p(']'),
          take_while1(fn(c) { c != ']' && c != '\n' }, "section name"),
        ),
        seq_right(skip_horiz_ws(), eol_or_eof()),
      ),
    ),
  )

  let kv_line = seq_right(
    many(blank_or_comment),
    seq_right(
      skip_horiz_ws(),
      bind(
        take_while1(
          fn(c) { c != '=' && c != '[' && c != '#' && c != '\n' && c != ' ' },
          "ini key",
        ),
        fn(k) {
          seq_right(
            skip_horiz_ws(),
            seq_right(
              char_p('='),
              seq_right(
                skip_horiz_ws(),
                bind(
                  take_while1(
                    fn(c) { c != '\n' && c != '\r' },
                    "ini value",
                  ),
                  fn(v) {
                    map(eol_or_eof(), fn(_) { { key: k, val: v } })
                  },
                ),
              ),
            ),
          )
        },
      ),
    ),
  )

  let section = bind(sec_hdr, fn(name) {
    map(many(kv_line), fn(entries) { { name, entries } })
  })

  seq_left(many(section), seq_right(many(blank_or_comment), eof_p()))
}

///|
pub fn csv_parser() -> Parser[Array[Array[String]]] {
  let quoted_field = map(
    between(
      char_p('"'),
      char_p('"'),
      many(
        alt(
          map(string_p("\"\""), fn(_) { '"'.to_int().to_uint16() }),
          satisfy(fn(c) { c != '"' }, "csv quoted char"),
        ),
      ),
    ),
    fn(chars) {
      let buf = StringBuilder()
      for i = 0; i < chars.length(); i = i + 1 {
        buf.write_char(Int::unsafe_to_char(chars[i].to_int()))
      }
      buf.to_string()
    },
  )

  let bare_field = {
    run: fn(inp) {
      let start = inp.pos
      let mut p = start
      while p < inp.src.length() {
        let c = inp.src[p]
        if c == ',' || c == '\n' || c == '\r' {
          break
        }
        p += 1
      }
      Ok(inp.src[start:p].to_owned(), { src: inp.src, pos: p })
    },
  }

  let field = alt(quoted_field, bare_field)
  let row = seq_left(
    sep_by(field, char_p(',')),
    alt(seq_right(optional_p(char_p('\r')), map(char_p('\n'), fn(_) { () })), eof_p()),
  )
  seq_left(
    many(
      {
        run: fn(inp) {
          if inp.pos >= inp.src.length() {
            Err(inp.pos, "eof")
          } else {
            (row.run)(inp)
          }
        },
      },
    ),
    eof_p(),
  )
}
