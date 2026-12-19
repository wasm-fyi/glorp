// Token kinds for the arbitrary-lookahead expression/declaration language (0..41)
const TOK_EOF : Int = 0
const TOK_IDENT : Int = 1
const TOK_INT : Int = 2
const TOK_STR : Int = 3
const TOK_LPAREN : Int = 4
const TOK_RPAREN : Int = 5
const TOK_LBRACE : Int = 6
const TOK_RBRACE : Int = 7
const TOK_LBRACK : Int = 8
const TOK_RBRACK : Int = 9
const TOK_LANGLE : Int = 10
const TOK_RANGLE : Int = 11
const TOK_COMMA : Int = 12
const TOK_SEMI : Int = 13
const TOK_COLON : Int = 14
const TOK_DOT : Int = 15
const TOK_ARROW : Int = 16      // ->
const TOK_FAT_ARROW : Int = 17  // =>
const TOK_EQ : Int = 18         // =
const TOK_EQEQ : Int = 19       // ==
const TOK_PLUS : Int = 20
const TOK_MINUS : Int = 21
const TOK_STAR : Int = 22
const TOK_SLASH : Int = 23
const TOK_AMP : Int = 24
const TOK_PIPE : Int = 25
const TOK_BANG : Int = 26
const TOK_QUESTION : Int = 27
const TOK_KW_FN : Int = 28
const TOK_KW_LET : Int = 29
const TOK_KW_IF : Int = 30
const TOK_KW_ELSE : Int = 31
const TOK_KW_RETURN : Int = 32
const TOK_KW_STRUCT : Int = 33
const TOK_KW_TYPE : Int = 34
const TOK_KW_MATCH : Int = 35
const TOK_KW_TRUE : Int = 36
const TOK_KW_FALSE : Int = 37
const TOK_KW_AS : Int = 38
const TOK_NUM_TYPES : Int = 39

priv struct Token {
  kind : Int
  lexeme : String
  line : Int
  col : Int
}

fn is_alpha_start(c : Int) -> Bool {
  (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95
}

fn is_alnum_cont(c : Int) -> Bool {
  is_alpha_start(c) || (c >= 48 && c <= 57)
}

fn is_dec_digit(c : Int) -> Bool {
  c >= 48 && c <= 57
}

fn is_ws(c : Int) -> Bool {
  c == 32 || c == 9 || c == 10 || c == 13
}

fn classify_keyword(s : String) -> Int {
  match s {
    "fn" => TOK_KW_FN
    "let" => TOK_KW_LET
    "if" => TOK_KW_IF
    "else" => TOK_KW_ELSE
    "return" => TOK_KW_RETURN
    "struct" => TOK_KW_STRUCT
    "type" => TOK_KW_TYPE
    "match" => TOK_KW_MATCH
    "true" => TOK_KW_TRUE
    "false" => TOK_KW_FALSE
    "as" => TOK_KW_AS
    _ => TOK_IDENT
  }
}

fn tokenize(src : String) -> Array[Token] {
  let len = src.length()
  let toks : Array[Token] = []
  let mut pos = 0
  let mut line = 1
  let mut col = 1

  while pos < len {
    let c = src.unsafe_get(pos).to_int()
    if is_ws(c) {
      if c == 10 {
        line = line + 1
        col = 1
      } else {
        col = col + 1
      }
      pos = pos + 1
      continue
    }
    // Line comment //
    if c == 47 && pos + 1 < len && src.unsafe_get(pos + 1).to_int() == 47 {
      pos = pos + 2
      col = col + 2
      while pos < len && src.unsafe_get(pos).to_int() != 10 {
        pos = pos + 1
        col = col + 1
      }
      continue
    }
    let start_line = line
    let start_col = col

    if is_alpha_start(c) {
      let buf = StringBuilder(capacity=16)
      while pos < len && is_alnum_cont(src.unsafe_get(pos).to_int()) {
        buf.write_char(src.unsafe_get(pos).to_int().unsafe_to_char())
        pos = pos + 1
        col = col + 1
      }
      let s = buf.to_string()
      toks.push({ kind: classify_keyword(s), lexeme: s, line: start_line, col: start_col })
      continue
    }

    if is_dec_digit(c) {
      let buf = StringBuilder(capacity=8)
      while pos < len && is_dec_digit(src.unsafe_get(pos).to_int()) {
        buf.write_char(src.unsafe_get(pos).to_int().unsafe_to_char())
        pos = pos + 1
        col = col + 1
      }
      toks.push({ kind: TOK_INT, lexeme: buf.to_string(), line: start_line, col: start_col })
      continue
    }

    if c == 34 {
      let buf = StringBuilder(capacity=16)
      pos = pos + 1
      col = col + 1
      while pos < len {
        let ch = src.unsafe_get(pos).to_int()
        pos = pos + 1
        col = col + 1
        if ch == 34 {
          break
        }
        if ch == 92 && pos < len {
          let esc = src.unsafe_get(pos).to_int()
          pos = pos + 1
          col = col + 1
          buf.write_char(esc.unsafe_to_char())
        } else {
          buf.write_char(ch.unsafe_to_char())
        }
      }
      toks.push({ kind: TOK_STR, lexeme: buf.to_string(), line: start_line, col: start_col })
      continue
    }

    let next = if pos + 1 < len { src.unsafe_get(pos + 1).to_int() } else { -1 }
    if c == 45 && next == 62 {
      toks.push({ kind: TOK_ARROW, lexeme: "->", line: start_line, col: start_col })
      pos = pos + 2
      col = col + 2
    } else if c == 61 && next == 62 {
      toks.push({ kind: TOK_FAT_ARROW, lexeme: "=>", line: start_line, col: start_col })
      pos = pos + 2
      col = col + 2
    } else if c == 61 && next == 61 {
      toks.push({ kind: TOK_EQEQ, lexeme: "==", line: start_line, col: start_col })
      pos = pos + 2
      col = col + 2
    } else {
      let kind = match c {
        40 => TOK_LPAREN
        41 => TOK_RPAREN
        123 => TOK_LBRACE
        125 => TOK_RBRACE
        91 => TOK_LBRACK
        93 => TOK_RBRACK
        60 => TOK_LANGLE
        62 => TOK_RANGLE
        44 => TOK_COMMA
        59 => TOK_SEMI
        58 => TOK_COLON
        46 => TOK_DOT
        61 => TOK_EQ
        43 => TOK_PLUS
        45 => TOK_MINUS
        42 => TOK_STAR
        47 => TOK_SLASH
        38 => TOK_AMP
        124 => TOK_PIPE
        33 => TOK_BANG
        63 => TOK_QUESTION
        _ => TOK_IDENT
      }
      let buf = StringBuilder(capacity=2)
      buf.write_char(c.unsafe_to_char())
      toks.push({ kind, lexeme: buf.to_string(), line: start_line, col: start_col })
      pos = pos + 1
      col = col + 1
    }
  }
  toks.push({ kind: TOK_EOF, lexeme: "", line, col })
  toks
}
