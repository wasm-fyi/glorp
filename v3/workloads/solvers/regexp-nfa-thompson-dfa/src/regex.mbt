// Regex AST, Recursive-Descent Parser, and Brzozowski Derivative Oracle
// Compact 32-symbol alphabet encoded in UInt bitsets:
// 0..9  -> '0'..'9'
// 10..25 -> 'a'..'p'
// 26..29 -> 'q'..'t' (or 'w','x','y','z') -> let's map:
//   0..9: '0'..'9'
//   10..25: 'a'..'p'
//   26..27: 'q','r'
//   28: '_'
//   29: '.'
//   30: '#'
//   31: '/'

let alpha_size : Int = 32
let all_alpha_mask : UInt = 0xFFFFFFFFU

fn char_to_sym(c : Char) -> Int {
  let code = c.to_int()
  if code >= '0'.to_int() && code <= '9'.to_int() {
    code - '0'.to_int()
  } else if code >= 'a'.to_int() && code <= 'r'.to_int() {
    10 + (code - 'a'.to_int())
  } else if c == '_' {
    28
  } else if c == '.' {
    29
  } else if c == '#' {
    30
  } else if c == '/' {
    31
  } else {
    // Fold other lowercase letters into 10..27 deterministically
    if code >= 's'.to_int() && code <= 'z'.to_int() {
      10 + ((code - 'a'.to_int()) % 18)
    } else {
      28
    }
  }
}

priv enum Regex {
  REmpty
  REps
  RSym(UInt) // 32-bit alphabet bitmask
  RConcat(Regex, Regex)
  RAlt(Regex, Regex)
  RStar(Regex)
}

priv struct Parser {
  chars : Array[Char]
  mut pos : Int
}

fn Parser::peek(self : Parser) -> Char? {
  if self.pos < self.chars.length() {
    Some(self.chars[self.pos])
  } else {
    None
  }
}

fn Parser::next(self : Parser) -> Char {
  let c = self.chars[self.pos]
  self.pos = self.pos + 1
  c
}

fn parse_class(p : Parser) -> Regex {
  ignore(p.next()) // '['
  let mut neg = false
  match p.peek() {
    Some('^') => {
      neg = true
      ignore(p.next())
    }
    _ => ()
  }
  let mut mask = 0U
  while p.pos < p.chars.length() {
    let c = p.next()
    if c == ']' {
      break
    }
    let mut start_c = c
    if c == '\\' && p.pos < p.chars.length() {
      start_c = p.next()
    }
    match p.peek() {
      Some('-') => {
        if p.pos + 1 < p.chars.length() && p.chars[p.pos + 1] != ']' {
          ignore(p.next()) // '-'
          let end_c = p.next()
          let sc = start_c.to_int()
          let ec = end_c.to_int()
          for code = sc; code <= ec; code = code + 1 {
            let s = char_to_sym(Int::unsafe_to_char(code))
            mask = mask | (1U << s)
          }
        } else {
          let s = char_to_sym(start_c)
          mask = mask | (1U << s)
        }
      }
      _ => {
        let s = char_to_sym(start_c)
        mask = mask | (1U << s)
      }
    }
  }
  if neg {
    mask = all_alpha_mask ^ mask
  }
  RSym(mask)
}

fn parse_atom(p : Parser) -> Regex {
  match p.peek() {
    None => REps
    Some('(') => {
      ignore(p.next())
      let inner = parse_alt(p)
      match p.peek() {
        Some(')') => ignore(p.next())
        _ => ()
      }
      inner
    }
    Some('[') => parse_class(p)
    Some('.') => {
      ignore(p.next())
      RSym(all_alpha_mask)
    }
    Some('\\') => {
      ignore(p.next())
      let c = p.next()
      RSym(1U << char_to_sym(c))
    }
    Some(c) => {
      ignore(p.next())
      RSym(1U << char_to_sym(c))
    }
  }
}

fn parse_rep(p : Parser) -> Regex {
  let mut r = parse_atom(p)
  while true {
    match p.peek() {
      Some('*') => {
        ignore(p.next())
        r = RStar(r)
      }
      Some('+') => {
        ignore(p.next())
        r = RConcat(r, RStar(r))
      }
      Some('?') => {
        ignore(p.next())
        r = RAlt(REps, r)
      }
      _ => break
    }
  }
  r
}

fn parse_concat(p : Parser) -> Regex {
  let items : Array[Regex] = []
  while true {
    match p.peek() {
      None | Some('|') | Some(')') => break
      _ => items.push(parse_rep(p))
    }
  }
  if items.length() == 0 {
    REps
  } else {
    let mut acc = items[0]
    for i = 1; i < items.length(); i = i + 1 {
      acc = RConcat(acc, items[i])
    }
    acc
  }
}

fn parse_alt(p : Parser) -> Regex {
  let mut acc = parse_concat(p)
  while true {
    match p.peek() {
      Some('|') => {
        ignore(p.next())
        acc = RAlt(acc, parse_concat(p))
      }
      _ => break
    }
  }
  acc
}

fn parse_regex(pat : String) -> Regex {
  let p : Parser = { chars: pat.to_array(), pos: 0 }
  parse_alt(p)
}

// Brzozowski derivative oracle (completely independent of Thompson NFA / Hopcroft DFA!)
fn r_nullable(r : Regex) -> Bool {
  match r {
    REmpty => false
    REps | RStar(_) => true
    RSym(_) => false
    RConcat(a, b) => r_nullable(a) && r_nullable(b)
    RAlt(a, b) => r_nullable(a) || r_nullable(b)
  }
}

fn smart_concat(a : Regex, b : Regex) -> Regex {
  match (a, b) {
    (REmpty, _) | (_, REmpty) => REmpty
    (REps, x) | (x, REps) => x
    _ => RConcat(a, b)
  }
}

fn smart_alt(a : Regex, b : Regex) -> Regex {
  match (a, b) {
    (REmpty, x) | (x, REmpty) => x
    _ => RAlt(a, b)
  }
}

fn r_deriv(r : Regex, sym : Int) -> Regex {
  match r {
    REmpty | REps => REmpty
    RSym(mask) => if (mask & (1U << sym)) != 0U { REps } else { REmpty }
    RAlt(a, b) => smart_alt(r_deriv(a, sym), r_deriv(b, sym))
    RStar(a) => smart_concat(r_deriv(a, sym), RStar(a))
    RConcat(a, b) => {
      let d1 = smart_concat(r_deriv(a, sym), b)
      if r_nullable(a) {
        smart_alt(d1, r_deriv(b, sym))
      } else {
        d1
      }
    }
  }
}

fn brzozowski_matches(r : Regex, syms : Array[Int]) -> Bool {
  let mut cur = r
  for i = 0; i < syms.length(); i = i + 1 {
    cur = r_deriv(cur, syms[i])
    match cur {
      REmpty => return false
      _ => ()
    }
  }
  r_nullable(cur)
}
