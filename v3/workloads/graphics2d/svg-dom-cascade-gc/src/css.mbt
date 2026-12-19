// CSS Selector & Stylesheet Parser with CSS3 Specificity & Combinator Matching

pub enum Combinator {
  Descendant // ' '
  Child      // '>'
  Adjacent   // '+'
  Sibling    // '~'
}

pub enum AttrMatchOp {
  Exists
  Exact
  Prefix
  Suffix
  Substring
}

pub struct AttrSelector {
  name : String
  op : AttrMatchOp
  value : String
}

pub enum PseudoClass {
  Root
  FirstChild
  LastChild
  NthChild(Int, Int) // an + b
  Not(CompoundSelector)
}

pub struct CompoundSelector {
  tag : String // "" means unspecified or '*'
  ids : Array[String]
  classes : Array[String]
  attrs : Array[AttrSelector]
  pseudos : Array[PseudoClass]
}

pub struct ComplexSelector {
  // Sequence: parts[0] (comb[0]) parts[1] ... parts[k-1]
  // Rightmost compound selector is parts[parts.length() - 1]
  parts : Array[CompoundSelector]
  combinators : Array[Combinator]
  spec_a : Int
  spec_b : Int
  spec_c : Int
}

pub struct CssDecl {
  prop : String
  value : String
  important : Bool
}

pub struct CssRule {
  selector : ComplexSelector
  decls : Array[CssDecl]
  order : Int
}

fn is_ident_char(c : Int) -> Bool {
  (c >= 97 && c <= 122) ||
  (c >= 65 && c <= 90) ||
  (c >= 48 && c <= 57) ||
  c == 45 || // '-'
  c == 95    // '_'
}

fn compound_specificity(c : CompoundSelector) -> (Int, Int, Int) {
  let mut a = c.ids.length()
  let mut b = c.classes.length() + c.attrs.length()
  let mut cc = if c.tag.length() > 0 && c.tag != "*" { 1 } else { 0 }
  for i = 0; i < c.pseudos.length(); i = i + 1 {
    match c.pseudos[i] {
      Not(inner) => {
        let (ia, ib, ic) = compound_specificity(inner)
        a = a + ia
        b = b + ib
        cc = cc + ic
      }
      _ => b = b + 1
    }
  }
  (a, b, cc)
}

fn parse_an_plus_b(expr_raw : String) -> (Int, Int) {
  let s = to_lower_ascii(trim_str(expr_raw))
  if s == "odd" {
    return (2, 1)
  }
  if s == "even" {
    return (2, 0)
  }
  let arr = to_chars(s)
  let n = arr.length()
  let mut n_idx = -1
  for i = 0; i < n; i = i + 1 {
    if arr[i] == 110 { // 'n'
      n_idx = i
      break
    }
  }
  if n_idx == -1 {
    let b = parse_double(s, 0.0).to_int()
    return (0, b)
  }
  let a_str = trim_str(chars_to_string(arr, 0, n_idx))
  let a = if a_str.length() == 0 || a_str == "+" {
    1
  } else if a_str == "-" {
    -1
  } else {
    parse_double(a_str, 1.0).to_int()
  }
  let rest = trim_str(chars_to_string(arr, n_idx + 1, n))
  let b = if rest.length() == 0 {
    0
  } else {
    // Strip spaces between sign and digits if e.g. "2n + 1"
    let sb = StringBuilder()
    for ch in rest {
      if ch != ' ' && ch != '\t' {
        sb.write_char(ch)
      }
    }
    parse_double(sb.to_string(), 0.0).to_int()
  }
  (a, b)
}

fn parse_compound_from_chars(arr : Array[Int], pos : Ref[Int]) -> CompoundSelector {
  let n = arr.length()
  let mut tag = ""
  let ids : Array[String] = []
  let classes : Array[String] = []
  let attrs : Array[AttrSelector] = []
  let pseudos : Array[PseudoClass] = []

  if pos.val < n && arr[pos.val] == 42 { // '*'
    tag = "*"
    pos.val = pos.val + 1
  } else if pos.val < n && is_ident_char(arr[pos.val]) {
    let start = pos.val
    while pos.val < n && is_ident_char(arr[pos.val]) {
      pos.val = pos.val + 1
    }
    tag = to_lower_ascii(chars_to_string(arr, start, pos.val))
  }

  while pos.val < n {
    let ch = arr[pos.val]
    if ch == 35 { // '#'
      pos.val = pos.val + 1
      let start = pos.val
      while pos.val < n && is_ident_char(arr[pos.val]) {
        pos.val = pos.val + 1
      }
      if pos.val > start {
        ids.push(chars_to_string(arr, start, pos.val))
      }
    } else if ch == 46 { // '.'
      pos.val = pos.val + 1
      let start = pos.val
      while pos.val < n && is_ident_char(arr[pos.val]) {
        pos.val = pos.val + 1
      }
      if pos.val > start {
        classes.push(chars_to_string(arr, start, pos.val))
      }
    } else if ch == 91 { // '['
      pos.val = pos.val + 1
      while pos.val < n && is_ws(arr[pos.val]) {
        pos.val = pos.val + 1
      }
      let astart = pos.val
      while pos.val < n && is_name_char(arr[pos.val]) {
        pos.val = pos.val + 1
      }
      let aname = to_lower_ascii(chars_to_string(arr, astart, pos.val))
      while pos.val < n && is_ws(arr[pos.val]) {
        pos.val = pos.val + 1
      }
      let mut op = Exists
      let mut aval = ""
      if pos.val < n && arr[pos.val] != 93 {
        if pos.val + 1 < n && arr[pos.val + 1] == 61 {
          let p = arr[pos.val]
          op = if p == 94 {
            Prefix
          } else if p == 36 {
            Suffix
          } else if p == 42 {
            Substring
          } else {
            Exact
          }
          pos.val = pos.val + 2
        } else if arr[pos.val] == 61 {
          op = Exact
          pos.val = pos.val + 1
        }
        while pos.val < n && is_ws(arr[pos.val]) {
          pos.val = pos.val + 1
        }
        if pos.val < n && (arr[pos.val] == 34 || arr[pos.val] == 39) {
          let q = arr[pos.val]
          pos.val = pos.val + 1
          let vstart = pos.val
          while pos.val < n && arr[pos.val] != q {
            pos.val = pos.val + 1
          }
          aval = chars_to_string(arr, vstart, pos.val)
          if pos.val < n {
            pos.val = pos.val + 1
          }
        } else {
          let vstart = pos.val
          while pos.val < n && arr[pos.val] != 93 && !is_ws(arr[pos.val]) {
            pos.val = pos.val + 1
          }
          aval = chars_to_string(arr, vstart, pos.val)
        }
      }
      while pos.val < n && arr[pos.val] != 93 {
        pos.val = pos.val + 1
      }
      if pos.val < n {
        pos.val = pos.val + 1
      }
      if aname.length() > 0 {
        attrs.push({ name: aname, op, value: aval })
      }
    } else if ch == 58 { // ':'
      pos.val = pos.val + 1
      let start = pos.val
      while pos.val < n && is_ident_char(arr[pos.val]) {
        pos.val = pos.val + 1
      }
      let pname = to_lower_ascii(chars_to_string(arr, start, pos.val))
      if pos.val < n && arr[pos.val] == 40 { // '('
        pos.val = pos.val + 1
        let mut depth = 1
        let arg_start = pos.val
        while pos.val < n && depth > 0 {
          if arr[pos.val] == 40 {
            depth = depth + 1
          } else if arr[pos.val] == 41 {
            depth = depth - 1
            if depth == 0 {
              break
            }
          }
          pos.val = pos.val + 1
        }
        let arg_str = chars_to_string(arr, arg_start, pos.val)
        if pos.val < n {
          pos.val = pos.val + 1
        }
        if pname == "nth-child" {
          let (ca, cb) = parse_an_plus_b(arg_str)
          pseudos.push(NthChild(ca, cb))
        } else if pname == "not" {
          let inner_arr = to_chars(trim_str(arg_str))
          let inner_pos : Ref[Int] = { val: 0 }
          let inner_comp = parse_compound_from_chars(inner_arr, inner_pos)
          pseudos.push(Not(inner_comp))
        }
      } else if pname == "root" {
        pseudos.push(Root)
      } else if pname == "first-child" {
        pseudos.push(FirstChild)
      } else if pname == "last-child" {
        pseudos.push(LastChild)
      }
    } else {
      break
    }
  }

  { tag, ids, classes, attrs, pseudos }
}

fn parse_complex_selector(sel_str : String) -> ComplexSelector? {
  let trimmed = trim_str(sel_str)
  if trimmed.length() == 0 {
    return None
  }
  let arr = to_chars(trimmed)
  let n = arr.length()
  let pos : Ref[Int] = { val: 0 }
  let parts : Array[CompoundSelector] = []
  let combinators : Array[Combinator] = []

  while pos.val < n {
    let comp = parse_compound_from_chars(arr, pos)
    parts.push(comp)
    let mut saw_ws = false
    while pos.val < n && is_ws(arr[pos.val]) {
      saw_ws = true
      pos.val = pos.val + 1
    }
    if pos.val >= n {
      break
    }
    let ch = arr[pos.val]
    if ch == 62 { // '>'
      combinators.push(Child)
      pos.val = pos.val + 1
    } else if ch == 43 { // '+'
      combinators.push(Adjacent)
      pos.val = pos.val + 1
    } else if ch == 126 { // '~'
      combinators.push(Sibling)
      pos.val = pos.val + 1
    } else if saw_ws {
      combinators.push(Descendant)
    } else {
      break
    }
    while pos.val < n && is_ws(arr[pos.val]) {
      pos.val = pos.val + 1
    }
  }

  if parts.length() == 0 || combinators.length() + 1 != parts.length() {
    return None
  }

  let mut sa = 0
  let mut sb = 0
  let mut sc = 0
  for i = 0; i < parts.length(); i = i + 1 {
    let (pa, pb, pc) = compound_specificity(parts[i])
    sa = sa + pa
    sb = sb + pb
    sc = sc + pc
  }
  Some({ parts, combinators, spec_a: sa, spec_b: sb, spec_c: sc })
}

pub fn parse_declarations(body : String) -> Array[CssDecl] {
  let out : Array[CssDecl] = []
  let arr = to_chars(body)
  let n = arr.length()
  let mut i = 0
  while i < n {
    let start = i
    while i < n && arr[i] != 59 { // ';'
      i = i + 1
    }
    let item = trim_str(chars_to_string(arr, start, i))
    if i < n {
      i = i + 1
    }
    if item.length() == 0 {
      continue
    }
    let iarr = to_chars(item)
    let mut colon = -1
    for k = 0; k < iarr.length(); k = k + 1 {
      if iarr[k] == 58 { // ':'
        colon = k
        break
      }
    }
    if colon <= 0 {
      continue
    }
    let prop = to_lower_ascii(trim_str(chars_to_string(iarr, 0, colon)))
    let mut val_raw = trim_str(chars_to_string(iarr, colon + 1, iarr.length()))
    let mut important = false
    let lower_val = to_lower_ascii(val_raw)
    if lower_val.has_suffix("!important") {
      important = true
      let varr = to_chars(val_raw)
      val_raw = trim_str(chars_to_string(varr, 0, varr.length() - 10))
    }
    if prop.length() > 0 && val_raw.length() > 0 {
      out.push({ prop, value: val_raw, important })
    }
  }
  out
}

fn strip_css_comments(css : String) -> String {
  let arr = to_chars(css)
  let n = arr.length()
  let sb = StringBuilder()
  let mut i = 0
  while i < n {
    if i + 1 < n && arr[i] == 47 && arr[i + 1] == 42 { // /*
      i = i + 2
      while i + 1 < n && !(arr[i] == 42 && arr[i + 1] == 47) {
        i = i + 1
      }
      i = i + 2
    } else {
      sb.write_char(arr[i].unsafe_to_char())
      i = i + 1
    }
  }
  sb.to_string()
}

pub fn parse_stylesheet(css_raw : String) -> Array[CssRule] {
  let css = strip_css_comments(css_raw)
  let arr = to_chars(css)
  let n = arr.length()
  let rules : Array[CssRule] = []
  let mut i = 0
  let mut order = 0

  while i < n {
    while i < n && is_ws(arr[i]) {
      i = i + 1
    }
    if i >= n {
      break
    }
    let sel_start = i
    while i < n && arr[i] != 123 { // '{'
      i = i + 1
    }
    if i >= n {
      break
    }
    let sel_list_str = chars_to_string(arr, sel_start, i)
    i = i + 1 // skip '{'
    let body_start = i
    while i < n && arr[i] != 125 { // '}'
      i = i + 1
    }
    let body_str = chars_to_string(arr, body_start, i)
    if i < n {
      i = i + 1
    }

    let decls = parse_declarations(body_str)
    if decls.length() == 0 {
      continue
    }
    // Split selector list on top-level commas
    let sarr = to_chars(sel_list_str)
    let mut s_start = 0
    let mut paren_depth = 0
    let mut bracket_depth = 0
    for k = 0; k <= sarr.length(); k = k + 1 {
      let at_end = k == sarr.length()
      let is_comma = if !at_end {
        if sarr[k] == 40 {
          paren_depth = paren_depth + 1
        } else if sarr[k] == 41 {
          paren_depth = paren_depth - 1
        } else if sarr[k] == 91 {
          bracket_depth = bracket_depth + 1
        } else if sarr[k] == 93 {
          bracket_depth = bracket_depth - 1
        }
        sarr[k] == 44 && paren_depth == 0 && bracket_depth == 0
      } else {
        false
      }
      if at_end || is_comma {
        let single = chars_to_string(sarr, s_start, k)
        match parse_complex_selector(single) {
          Some(cs) => {
            rules.push({ selector: cs, decls, order })
            order = order + 1
          }
          None => ()
        }
        s_start = k + 1
      }
    }
  }
  rules
}

fn match_attr(node : SvgNode, a : AttrSelector) -> Bool {
  match node.attrs.get(a.name) {
    None => false
    Some(val) =>
      match a.op {
        Exists => true
        Exact => val == a.value
        Prefix => val.has_prefix(a.value)
        Suffix => val.has_suffix(a.value)
        Substring => val.contains(a.value)
      }
  }
}

fn match_nth(one_based_idx : Int, a : Int, b : Int) -> Bool {
  if a == 0 {
    return one_based_idx == b
  }
  let diff = one_based_idx - b
  if a > 0 {
    diff >= 0 && diff % a == 0
  } else {
    diff <= 0 && diff % (-a) == 0
  }
}

fn match_compound(node : SvgNode, comp : CompoundSelector) -> Bool {
  if comp.tag.length() > 0 && comp.tag != "*" && node.tag != comp.tag {
    return false
  }
  for i = 0; i < comp.ids.length(); i = i + 1 {
    if node.id_attr != comp.ids[i] {
      return false
    }
  }
  for i = 0; i < comp.classes.length(); i = i + 1 {
    let target_cls = comp.classes[i]
    let mut found = false
    for j = 0; j < node.classes.length(); j = j + 1 {
      if node.classes[j] == target_cls {
        found = true
        break
      }
    }
    if !found {
      return false
    }
  }
  for i = 0; i < comp.attrs.length(); i = i + 1 {
    if !match_attr(node, comp.attrs[i]) {
      return false
    }
  }
  for i = 0; i < comp.pseudos.length(); i = i + 1 {
    match comp.pseudos[i] {
      Root => if node.tag != "svg" { return false }
      FirstChild => if node.sibling_index != 0 { return false }
      LastChild => if node.sibling_index + 1 != node.sibling_count { return false }
      NthChild(a, b) => if !match_nth(node.sibling_index + 1, a, b) { return false }
      Not(inner) => if match_compound(node, inner) { return false }
    }
  }
  true
}

fn match_complex_at(
  doc : SvgDoc,
  node : SvgNode,
  sel : ComplexSelector,
  part_idx : Int,
) -> Bool {
  if !match_compound(node, sel.parts[part_idx]) {
    return false
  }
  if part_idx == 0 {
    return true
  }
  let comb = sel.combinators[part_idx - 1]
  match comb {
    Child => {
      if node.parent_id <= 0 {
        return false
      }
      let parent = doc.nodes_by_id_num[node.parent_id]
      match_complex_at(doc, parent, sel, part_idx - 1)
    }
    Descendant => {
      let mut pid = node.parent_id
      while pid > 0 {
        let anc = doc.nodes_by_id_num[pid]
        if match_complex_at(doc, anc, sel, part_idx - 1) {
          return true
        }
        pid = anc.parent_id
      }
      false
    }
    Adjacent => {
      if node.parent_id < 0 || node.sibling_index <= 0 {
        return false
      }
      let parent = doc.nodes_by_id_num[node.parent_id]
      let prev_sib = parent.children[node.sibling_index - 1]
      match_complex_at(doc, prev_sib, sel, part_idx - 1)
    }
    Sibling => {
      if node.parent_id < 0 || node.sibling_index <= 0 {
        return false
      }
      let parent = doc.nodes_by_id_num[node.parent_id]
      let mut idx = node.sibling_index - 1
      while idx >= 0 {
        if match_complex_at(doc, parent.children[idx], sel, part_idx - 1) {
          return true
        }
        idx = idx - 1
      }
      false
    }
  }
}

pub fn selector_matches(doc : SvgDoc, node : SvgNode, sel : ComplexSelector) -> Bool {
  match_complex_at(doc, node, sel, sel.parts.length() - 1)
}
