///|
priv enum LayoutCtx {
  Explicit
  Layout(Int, Bool) // (col, is_let_block)
}

///|
pub struct LayoutStats {
  tokens : Array[Token]
  vopen_count : Int
  vsemi_count : Int
  vclose_count : Int
  max_depth : Int
}

///|
fn is_layout_trigger(k : TokKind) -> Bool {
  match k {
    KwWhere | KwLet | KwDo | KwOf => true
    _ => false
  }
}

///|
/// Haskell 2010 Report Section 10.3 pre-pass: inserts `LayoutStart(col)` after
/// `where`/`let`/`do`/`of` when not followed by `{`, and `Indent(col)` at the
/// first token of each line.
fn insert_layout_markers(phys : Array[Token]) -> Array[Token] {
  let out : Array[Token] = []
  let n = phys.length()
  if n == 0 {
    return out
  }

  // Handle implicit module header start (when first token is not `module` or `{`)
  let mut idx = 0
  let first = phys[0]
  if first.kind != KwModule && first.kind != LBrace && first.kind != Eof {
    out.push({ kind: LayoutStart(first.col, false), line: first.line, col: first.col })
  }

  let mut prev_line = -1
  let mut after_trigger = false
  let mut trigger_is_let = false

  while idx < n {
    let tok = phys[idx]
    if tok.kind == Eof {
      break
    }

    if after_trigger {
      let is_let = trigger_is_let
      after_trigger = false
      trigger_is_let = false
      if tok.kind == LBrace {
        out.push(tok)
        prev_line = tok.line
        idx += 1
        continue
      } else {
        out.push({ kind: LayoutStart(tok.col, is_let), line: tok.line, col: tok.col })
        out.push(tok)
        prev_line = tok.line
        if is_layout_trigger(tok.kind) {
          after_trigger = true
          trigger_is_let = tok.kind == KwLet
        }
        idx += 1
        continue
      }
    }

    if prev_line != -1 && tok.line > prev_line {
      out.push({ kind: Indent(tok.col), line: tok.line, col: tok.col })
    }

    out.push(tok)
    prev_line = tok.line
    if is_layout_trigger(tok.kind) {
      after_trigger = true
      trigger_is_let = tok.kind == KwLet
    }
    idx += 1
  }

  if after_trigger {
    let last = phys[n - 1]
    out.push({ kind: LayoutStart(0, trigger_is_let), line: last.line, col: last.col })
  }
  out.push(phys[n - 1]) // Eof
  out
}

///|
/// Applies the Haskell 2010 Section 10.3 `L(tokens, stack)` layout offside-rule
/// algorithm, transforming `LayoutStart` and `Indent` markers into explicit
/// `VOpen` (`{`), `VSemi` (`;`), and `VClose` (`}`) virtual delimiter tokens.
pub fn apply_haskell_layout(phys : Array[Token]) -> LayoutStats {
  let marked = insert_layout_markers(phys)
  let out : Array[Token] = []
  let stack : Array[LayoutCtx] = []
  let mut vopen = 0
  let mut vsemi = 0
  let mut vclose = 0
  let mut max_depth = 0
  let paren_stack : Array[Int] = []

  fn push_ctx(ctx : LayoutCtx) -> Unit {
    stack.push(ctx)
    if stack.length() > max_depth {
      max_depth = stack.length()
    }
  }

  fn top_indent() -> Int {
    if stack.length() == 0 {
      return 0
    }
    match stack[stack.length() - 1] {
      Layout(m, _) => m
      Explicit => -1
    }
  }

  let mut i = 0
  let n = marked.length()
  while i < n {
    let tok = marked[i]
    match tok.kind {
      LayoutStart(col, is_let) => {
        let m = top_indent()
        if stack.length() == 0 || col > m {
          out.push({ kind: VOpen, line: tok.line, col: tok.col })
          vopen += 1
          push_ctx(Layout(col, is_let))
        } else {
          // Empty layout block `{ }` followed by `< col >`
          out.push({ kind: VOpen, line: tok.line, col: tok.col })
          out.push({ kind: VClose, line: tok.line, col: tok.col })
          vopen += 1
          vclose += 1
          // Re-process as Indent(col)
          let mut cur_m = top_indent()
          while stack.length() > 0 && cur_m >= 0 && col < cur_m {
            let _ = stack.pop()
            out.push({ kind: VClose, line: tok.line, col: tok.col })
            vclose += 1
            cur_m = top_indent()
          }
          if stack.length() > 0 && cur_m >= 0 && col == cur_m {
            out.push({ kind: VSemi, line: tok.line, col: tok.col })
            vsemi += 1
          }
        }
        i += 1
      }
      Indent(col) => {
        let mut m = top_indent()
        while stack.length() > 0 && m >= 0 && col < m {
          let _ = stack.pop()
          out.push({ kind: VClose, line: tok.line, col: tok.col })
          vclose += 1
          m = top_indent()
        }
        if stack.length() > 0 && m >= 0 && col == m {
          out.push({ kind: VSemi, line: tok.line, col: tok.col })
          vsemi += 1
        }
        i += 1
      }
      LBrace => {
        out.push(tok)
        push_ctx(Explicit)
        i += 1
      }
      RBrace => {
        // Close any implicit layout blocks if needed? In valid Haskell `}` matches `Explicit`.
        if stack.length() > 0 {
          match stack[stack.length() - 1] {
            Explicit => {
              let _ = stack.pop()
            }
            Layout(_, _) => ()
          }
        }
        out.push(tok)
        i += 1
      }
      LParen | LBracket => {
        paren_stack.push(stack.length())
        out.push(tok)
        i += 1
      }
      RParen | RBracket => {
        let target_len = match paren_stack.pop() {
          Some(l) => l
          None => 0
        }
        while stack.length() > target_len {
          match stack[stack.length() - 1] {
            Layout(_, _) => {
              let _ = stack.pop()
              out.push({ kind: VClose, line: tok.line, col: tok.col })
              vclose += 1
            }
            Explicit => break
          }
        }
        out.push(tok)
        i += 1
      }
      Comma => {
        if stack.length() > 0 && paren_stack.length() > 0 {
          let p_depth = paren_stack[paren_stack.length() - 1]
          if stack.length() > p_depth {
            match stack[stack.length() - 1] {
              Layout(_, true) => {
                let _ = stack.pop()
                out.push({ kind: VClose, line: tok.line, col: tok.col })
                vclose += 1
              }
              _ => ()
            }
          }
        }
        out.push(tok)
        i += 1
      }
      KwIn => {
        // Haskell 2010 Note 5 parse-error rule: `in` closes an open `let` layout block!
        if stack.length() > 0 {
          match stack[stack.length() - 1] {
            Layout(_, true) => {
              let _ = stack.pop()
              out.push({ kind: VClose, line: tok.line, col: tok.col })
              vclose += 1
            }
            _ => ()
          }
        }
        out.push(tok)
        i += 1
      }
      Eof => {
        while stack.length() > 0 {
          match stack.pop() {
            Some(Layout(_, _)) => {
              out.push({ kind: VClose, line: tok.line, col: tok.col })
              vclose += 1
            }
            _ => ()
          }
        }
        out.push(tok)
        i += 1
      }
      _ => {
        out.push(tok)
        i += 1
      }
    }
  }

  {
    tokens: out,
    vopen_count: vopen,
    vsemi_count: vsemi,
    vclose_count: vclose,
    max_depth,
  }
}
