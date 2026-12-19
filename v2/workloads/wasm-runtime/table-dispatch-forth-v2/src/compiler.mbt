fn tokenize(src : String) -> Array[String] {
  let tokens : Array[String] = []
  let mut buf = StringBuilder::new()
  let mut has_chars = false
  let len = src.length()
  let mut i = 0
  while i < len {
    let ch = src[i].to_int()
    if ch == 92 { // '\' line comment
      if has_chars {
        tokens.push(buf.to_string())
        buf = StringBuilder::new()
        has_chars = false
      }
      while i < len && src[i].to_int() != 10 {
        i = i + 1
      }
    } else if ch == 32 || ch == 9 || ch == 10 || ch == 13 {
      if has_chars {
        tokens.push(buf.to_string())
        buf = StringBuilder::new()
        has_chars = false
      }
    } else if ch >= 97 && ch <= 122 {
      buf.write_char((ch - 32).unsafe_to_char())
      has_chars = true
    } else {
      buf.write_char(ch.unsafe_to_char())
      has_chars = true
    }
    i = i + 1
  }
  if has_chars {
    tokens.push(buf.to_string())
  }
  tokens
}

fn parse_int_token(tok : String) -> Int? {
  let len = tok.length()
  if len == 0 {
    return None
  }
  let mut idx = 0
  let mut neg = false
  if tok[0].to_int() == 45 {
    if len == 1 {
      return None
    }
    neg = true
    idx = 1
  }
  let mut base = 10
  if idx + 1 < len && tok[idx].to_int() == 48 && tok[idx + 1].to_int() == 88 {
    base = 16
    idx = idx + 2
  }
  if idx >= len {
    return None
  }
  let mut acc = 0
  while idx < len {
    let c = tok[idx].to_int()
    let digit = if c >= 48 && c <= 57 {
      c - 48
    } else if base == 16 && c >= 65 && c <= 70 {
      c - 55
    } else {
      return None
    }
    if digit >= base {
      return None
    }
    acc = acc * base + digit
    idx = idx + 1
  }
  Some(if neg { -acc } else { acc })
}

priv enum CfMark {
  IfMark(Int)
  ElseMark(Int)
  BeginMark(Int)
  WhileMark(Int, Int) // (begin_pc, zbranch_patch_pc)
  DoMark(Int, Array[Int]) // (loop_body_pc, leave_patches)
}

pub fn compile_forth(
  vm : ForthVm,
  core : CoreTokens,
  source : String,
) -> Int {
  let tokens = tokenize(source)
  let main_code : Array[Int] = []
  let cf_stack : Array[CfMark] = []
  let mut in_colon = false
  let mut colon_name = ""
  let mut colon_start = 0

  let emit = fn(word_val : Int) {
    if in_colon {
      vm.code.push(word_val)
    } else {
      main_code.push(word_val)
    }
  }

  let cur_len = fn() -> Int {
    if in_colon {
      vm.code.length()
    } else {
      main_code.length()
    }
  }

  let patch_at = fn(pos : Int, val : Int) {
    if in_colon {
      vm.code[pos] = val
    } else {
      main_code[pos] = val
    }
  }

  let mut i = 0
  let n = tokens.length()
  while i < n {
    let t = tokens[i]
    if t == ":" {
      i = i + 1
      colon_name = tokens[i]
      colon_start = vm.code.length()
      in_colon = true
    } else if t == ";" {
      vm.code.push(core.exit_tok)
      let _ = vm.register_colon(colon_name, colon_start)
      in_colon = false
    } else if t == "VARIABLE" {
      i = i + 1
      let vname = tokens[i]
      let addr = vm.here
      vm.here = vm.here + 1
      let _ = vm.register_const(vname, addr)
    } else if t == "CONSTANT" {
      i = i + 1
      let cname = tokens[i]
      // Expect previous literal pushed onto main_code: pop (lit, val)
      if main_code.length() >= 2 {
        let val = main_code.pop().unwrap()
        let _ = main_code.pop()
        let _ = vm.register_const(cname, val)
      }
    } else if t == "ALLOT" {
      if main_code.length() >= 2 {
        let cells = main_code.pop().unwrap()
        let _ = main_code.pop()
        vm.here = vm.here + cells
      }
    } else if t == "IF" {
      emit(core.zbranch)
      let patch_pos = cur_len()
      emit(0)
      cf_stack.push(CfMark::IfMark(patch_pos))
    } else if t == "ELSE" {
      emit(core.branch)
      let else_patch = cur_len()
      emit(0)
      match cf_stack.pop() {
        Some(CfMark::IfMark(if_patch)) => {
          let dest = if in_colon { cur_len() } else { vm.code.length() + cur_len() }
          patch_at(if_patch, dest)
          cf_stack.push(CfMark::ElseMark(else_patch))
        }
        _ => ()
      }
    } else if t == "THEN" {
      match cf_stack.pop() {
        Some(CfMark::IfMark(p)) | Some(CfMark::ElseMark(p)) => {
          let dest = if in_colon { cur_len() } else { vm.code.length() + cur_len() }
          patch_at(p, dest)
        }
        _ => ()
      }
    } else if t == "BEGIN" {
      let dest = if in_colon { cur_len() } else { vm.code.length() + cur_len() }
      cf_stack.push(CfMark::BeginMark(dest))
    } else if t == "UNTIL" {
      match cf_stack.pop() {
        Some(CfMark::BeginMark(begin_pc)) => {
          emit(core.zbranch)
          emit(begin_pc)
        }
        _ => ()
      }
    } else if t == "WHILE" {
      match cf_stack.pop() {
        Some(CfMark::BeginMark(begin_pc)) => {
          emit(core.zbranch)
          let p = cur_len()
          emit(0)
          cf_stack.push(CfMark::WhileMark(begin_pc, p))
        }
        _ => ()
      }
    } else if t == "REPEAT" {
      match cf_stack.pop() {
        Some(CfMark::WhileMark(begin_pc, p)) => {
          emit(core.branch)
          emit(begin_pc)
          let dest = if in_colon { cur_len() } else { vm.code.length() + cur_len() }
          patch_at(p, dest)
        }
        _ => ()
      }
    } else if t == "DO" {
      emit(core.do_tok)
      let body_pc = if in_colon { cur_len() } else { vm.code.length() + cur_len() }
      cf_stack.push(CfMark::DoMark(body_pc, []))
    } else if t == "LEAVE" {
      match cf_stack.last() {
        Some(CfMark::DoMark(_, leaves)) => {
          emit(core.leave_tok)
          let p = cur_len()
          emit(0)
          leaves.push(p)
        }
        _ => ()
      }
    } else if t == "LOOP" {
      match cf_stack.pop() {
        Some(CfMark::DoMark(body_pc, leaves)) => {
          emit(core.loop_tok)
          emit(body_pc)
          let after_pc = if in_colon { cur_len() } else { vm.code.length() + cur_len() }
          for lp in leaves {
            patch_at(lp, after_pc)
          }
        }
        _ => ()
      }
    } else if t == "+LOOP" {
      match cf_stack.pop() {
        Some(CfMark::DoMark(body_pc, leaves)) => {
          emit(core.plus_loop_tok)
          emit(body_pc)
          let after_pc = if in_colon { cur_len() } else { vm.code.length() + cur_len() }
          for lp in leaves {
            patch_at(lp, after_pc)
          }
        }
        _ => ()
      }
    } else {
      match vm.dict.get(t) {
        Some(tok_id) => emit(tok_id)
        None => {
          match parse_int_token(t) {
            Some(v) => {
              emit(core.lit)
              emit(v)
            }
            None => ()
          }
        }
      }
    }
    i = i + 1
  }

  let entry = vm.code.length()
  // Relocate branch targets in main_code if needed?
  // Note: dests in main_code were already offset by vm.code.length() BEFORE main_code was appended,
  // provided no colon defs happened after a main_code branch opened!
  for c in main_code {
    vm.code.push(c)
  }
  vm.code.push(core.halt_tok)
  entry
}
