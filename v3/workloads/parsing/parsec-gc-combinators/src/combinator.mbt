///|
pub struct ParseInput {
  src : String
  pos : Int
}

///|
pub enum ParseResult[T] {
  Ok(T, ParseInput)
  Err(Int, String)
}

///|
/// First-class WasmGC parser closure using `typed-function-references` (`call_ref`).
pub struct Parser[T] {
  run : (ParseInput) -> ParseResult[T]
}

///|
pub fn[T] Parser::parse(self : Parser[T], src : String) -> ParseResult[T] {
  (self.run)({ src, pos: 0 })
}

///|
pub fn[T] pure(val : T) -> Parser[T] {
  { run: fn(inp) { Ok(val, inp) } }
}

///|
pub fn[T] fail_p(msg : String) -> Parser[T] {
  { run: fn(inp) { Err(inp.pos, msg) } }
}

///|
pub fn satisfy(pred : (UInt16) -> Bool, label : String) -> Parser[UInt16] {
  {
    run: fn(inp) {
      if inp.pos < inp.src.length() {
        let c = inp.src[inp.pos]
        if pred(c) {
          Ok(c, { src: inp.src, pos: inp.pos + 1 })
        } else {
          Err(inp.pos, "expected " + label)
        }
      } else {
        Err(inp.pos, "unexpected eof: " + label)
      }
    },
  }
}

///|
pub fn char_p(ch : UInt16) -> Parser[UInt16] {
  satisfy(fn(c) { c == ch }, "char")
}

///|
pub fn eof_p() -> Parser[Unit] {
  {
    run: fn(inp) {
      if inp.pos >= inp.src.length() {
        Ok((), inp)
      } else {
        Err(inp.pos, "expected eof")
      }
    },
  }
}

///|
pub fn string_p(lit : String) -> Parser[String] {
  {
    run: fn(inp) {
      let n = lit.length()
      if inp.pos + n > inp.src.length() {
        return Err(inp.pos, "expected " + lit)
      }
      for i = 0; i < n; i = i + 1 {
        if inp.src[inp.pos + i] != lit[i] {
          return Err(inp.pos, "expected " + lit)
        }
      }
      Ok(lit, { src: inp.src, pos: inp.pos + n })
    },
  }
}

///|
pub fn[A, B] map(p : Parser[A], f : (A) -> B) -> Parser[B] {
  {
    run: fn(inp) {
      match (p.run)(inp) {
        Ok(a, rest) => Ok(f(a), rest)
        Err(pos, msg) => Err(pos, msg)
      }
    },
  }
}

///|
pub fn[A, B] bind(p : Parser[A], f : (A) -> Parser[B]) -> Parser[B] {
  {
    run: fn(inp) {
      match (p.run)(inp) {
        Ok(a, rest) => ((f(a)).run)(rest)
        Err(pos, msg) => Err(pos, msg)
      }
    },
  }
}

///|
pub fn[A, B] seq_left(pa : Parser[A], pb : Parser[B]) -> Parser[A] {
  bind(pa, fn(a) { map(pb, fn(_) { a }) })
}

///|
pub fn[A, B] seq_right(pa : Parser[A], pb : Parser[B]) -> Parser[B] {
  bind(pa, fn(_) { pb })
}

///|
pub fn[A] alt(p1 : Parser[A], p2 : Parser[A]) -> Parser[A] {
  {
    run: fn(inp) {
      match (p1.run)(inp) {
        Ok(v, rest) => Ok(v, rest)
        Err(_, _) => (p2.run)(inp)
      }
    },
  }
}

///|
pub fn[A] choice(ps : Array[Parser[A]]) -> Parser[A] {
  {
    run: fn(inp) {
      let mut last_err_pos = inp.pos
      let mut last_err_msg = "empty choice"
      for i = 0; i < ps.length(); i = i + 1 {
        match ((ps[i]).run)(inp) {
          Ok(v, rest) => return Ok(v, rest)
          Err(ep, em) => {
            last_err_pos = ep
            last_err_msg = em
          }
        }
      }
      Err(last_err_pos, last_err_msg)
    },
  }
}

///|
pub fn[A] optional_p(p : Parser[A]) -> Parser[A?] {
  alt(map(p, fn(x) { Some(x) }), pure(None))
}

///|
pub fn[A] many(p : Parser[A]) -> Parser[Array[A]] {
  {
    run: fn(inp) {
      let items : Array[A] = []
      let mut cur = inp
      while true {
        match (p.run)(cur) {
          Ok(v, next_inp) => {
            if next_inp.pos == cur.pos {
              break
            }
            items.push(v)
            cur = next_inp
          }
          Err(_, _) => break
        }
      }
      Ok(items, cur)
    },
  }
}

///|
pub fn[A] many1(p : Parser[A]) -> Parser[Array[A]] {
  bind(p, fn(first) {
    map(many(p), fn(rest) {
      let out : Array[A] = [first]
      for i = 0; i < rest.length(); i = i + 1 {
        out.push(rest[i])
      }
      out
    })
  })
}

///|
pub fn[A, S] sep_by(p : Parser[A], sep : Parser[S]) -> Parser[Array[A]] {
  {
    run: fn(inp) {
      let out : Array[A] = []
      match (p.run)(inp) {
        Err(_, _) => Ok(out, inp)
        Ok(first, cur0) => {
          let mut cur = cur0
          out.push(first)
          while true {
            match (sep.run)(cur) {
              Err(_, _) => break
              Ok(_, after_sep) =>
                match (p.run)(after_sep) {
                  Err(_, _) => break
                  Ok(v, next_cur) => {
                    if next_cur.pos == cur.pos {
                      break
                    }
                    out.push(v)
                    cur = next_cur
                  }
                }
            }
          }
          Ok(out, cur)
        }
      }
    },
  }
}

///|
pub fn[L, A, R] between(
  open : Parser[L],
  close : Parser[R],
  body : Parser[A],
) -> Parser[A] {
  seq_right(open, seq_left(body, close))
}

///|
pub fn[A] chainl1(p : Parser[A], op : Parser[(A, A) -> A]) -> Parser[A] {
  {
    run: fn(inp) {
      match (p.run)(inp) {
        Err(pos, msg) => Err(pos, msg)
        Ok(acc0, cur0) => {
          let mut acc = acc0
          let mut cur = cur0
          while true {
            match (op.run)(cur) {
              Err(_, _) => break
              Ok(f, after_op) =>
                match (p.run)(after_op) {
                  Err(_, _) => break
                  Ok(rhs, next_cur) => {
                    acc = f(acc, rhs)
                    cur = next_cur
                  }
                }
            }
          }
          Ok(acc, cur)
        }
      }
    },
  }
}

///|
pub fn[A] chainr1(p : Parser[A], op : Parser[(A, A) -> A]) -> Parser[A] {
  bind(p, fn(x) {
    alt(
      bind(op, fn(f) { map(chainr1(p, op), fn(y) { f(x, y) }) }),
      pure(x),
    )
  })
}

///|
pub fn[A] delay_p(thunk : () -> Parser[A]) -> Parser[A] {
  { run: fn(inp) { ((thunk()).run)(inp) } }
}

///|
pub fn[A] not_followed_by(p : Parser[A]) -> Parser[Unit] {
  {
    run: fn(inp) {
      match (p.run)(inp) {
        Ok(_, _) => Err(inp.pos, "unexpected lookahead match")
        Err(_, _) => Ok((), inp)
      }
    },
  }
}

///|
pub fn skip_ws() -> Parser[Unit] {
  {
    run: fn(inp) {
      let mut p = inp.pos
      let n = inp.src.length()
      while p < n {
        let c = inp.src[p]
        if c == ' ' || c == '\t' || c == '\n' || c == '\r' {
          p += 1
        } else {
          break
        }
      }
      Ok((), { src: inp.src, pos: p })
    },
  }
}

///|
pub fn[A] lexeme(p : Parser[A]) -> Parser[A] {
  seq_left(p, skip_ws())
}

///|
pub fn sym(lit : String) -> Parser[String] {
  lexeme(string_p(lit))
}

///|
pub fn take_while1(pred : (UInt16) -> Bool, label : String) -> Parser[String] {
  {
    run: fn(inp) {
      let start = inp.pos
      let mut p = start
      let n = inp.src.length()
      while p < n && pred(inp.src[p]) {
        p += 1
      }
      if p == start {
        Err(start, "expected " + label)
      } else {
        Ok(inp.src[start:p].to_owned(), { src: inp.src, pos: p })
      }
    },
  }
}

///|
pub fn is_digit_ch(c : UInt16) -> Bool {
  c >= '0' && c <= '9'
}

///|
pub fn is_alpha_ch(c : UInt16) -> Bool {
  (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_'
}

///|
pub fn is_alnum_ch(c : UInt16) -> Bool {
  is_alpha_ch(c) || is_digit_ch(c)
}

///|
pub fn int_lit_p() -> Parser[Int64] {
  lexeme(
    bind(optional_p(char_p('-')), fn(sign) {
      map(take_while1(is_digit_ch, "integer"), fn(digits) {
        let mut v : Int64 = 0L
        for i = 0; i < digits.length(); i = i + 1 {
          v = v * 10L + (digits[i].to_int() - '0'.to_int()).to_int64()
        }
        match sign {
          Some(_) => -v
          None => v
        }
      })
    }),
  )
}

///|
pub fn ident_p() -> Parser[String] {
  lexeme(
    bind(satisfy(is_alpha_ch, "ident start"), fn(first) {
      map(
        {
          run: fn(inp) {
            let start = inp.pos
            let mut p = start
            while p < inp.src.length() && is_alnum_ch(inp.src[p]) {
              p += 1
            }
            Ok(inp.src[start:p].to_owned(), { src: inp.src, pos: p })
          },
        },
        fn(rest) {
          let buf = StringBuilder()
          buf.write_char(Int::unsafe_to_char(first.to_int()))
          buf.write_string(rest)
          buf.to_string()
        },
      )
    }),
  )
}

///|
pub fn quoted_str_p() -> Parser[String] {
  {
    run: fn(inp) {
      let n = inp.src.length()
      if inp.pos >= n || inp.src[inp.pos] != '"' {
        return Err(inp.pos, "expected string quote")
      }
      let mut p = inp.pos + 1
      let buf = StringBuilder()
      while p < n && inp.src[p] != '"' {
        if inp.src[p] == '\\' && p + 1 < n {
          p += 1
          match inp.src[p] {
            'n' => buf.write_char('\n')
            't' => buf.write_char('\t')
            'r' => buf.write_char('\r')
            '"' => buf.write_char('"')
            '\\' => buf.write_char('\\')
            other => buf.write_char(Int::unsafe_to_char(other.to_int()))
          }
          p += 1
        } else {
          buf.write_char(Int::unsafe_to_char(inp.src[p].to_int()))
          p += 1
        }
      }
      if p >= n || inp.src[p] != '"' {
        return Err(p, "unterminated string")
      }
      p += 1
      while p < n &&
            (inp.src[p] == ' ' || inp.src[p] == '\t' || inp.src[p] == '\n' || inp.src[p] == '\r') {
        p += 1
      }
      Ok(buf.to_string(), { src: inp.src, pos: p })
    },
  }
}
