///|
fn is_ws(c : UInt16) -> Bool {
  c == ' ' || c == '\t' || c == '\r'
}

///|
fn is_id_char(c : UInt16) -> Bool {
  (c >= 'a' && c <= 'z') ||
  (c >= 'A' && c <= 'Z') ||
  (c >= '0' && c <= '9') ||
  c == '_' ||
  c == '-' ||
  c == '.'
}

///|
fn trim_str(s : String) -> String {
  let n = s.length()
  let mut l = 0
  while l < n && is_ws(s[l]) {
    l += 1
  }
  let mut r = n
  while r > l && is_ws(s[r - 1]) {
    r -= 1
  }
  s[l:r].to_owned()
}

///|
fn strip_quotes(s : String) -> String {
  let t = trim_str(s)
  let n = t.length()
  if n >= 2 && t[0] == '"' && t[n - 1] == '"' {
    t[1:n - 1].to_owned()
  } else if n >= 4 && t[0] == '"' && t[1] == '`' && t[n - 2] == '`' && t[n - 1] == '"' {
    t[2:n - 2].to_owned()
  } else {
    t
  }
}

///|
fn parse_direction(s : String) -> Direction {
  match trim_str(s) {
    "LR" => LR
    "RL" => RL
    "BT" => BT
    "TB" => TB
    _ => TD
  }
}

///|
fn starts_with_at(s : String, pos : Int, pat : String) -> Bool {
  let pn = pat.length()
  if pos + pn > s.length() {
    return false
  }
  for i = 0; i < pn; i = i + 1 {
    if s[pos + i] != pat[i] {
      return false
    }
  }
  true
}

///|
fn read_delimited_label(
  line : String,
  start : Int,
  close_pat : String,
) -> (String, Int) {
  let n = line.length()
  let mut i = start
  let buf = StringBuilder()
  let mut in_quotes = false
  while i < n {
    if line[i] == '"' {
      in_quotes = !in_quotes
      buf.write_char('"')
      i += 1
      continue
    }
    if !in_quotes && starts_with_at(line, i, close_pat) {
      return (strip_quotes(buf.to_string()), i + close_pat.length())
    }
    if line[i] == '\\' && i + 1 < n {
      i += 1
      buf.write_char(Int::unsafe_to_char(line[i].to_int()))
      i += 1
    } else {
      buf.write_char(Int::unsafe_to_char(line[i].to_int()))
      i += 1
    }
  }
  (strip_quotes(buf.to_string()), i)
}

///|
priv struct ParsedEdgeOp {
  style : EdgeStyle
  label : String
  rank : Int
  next_pos : Int
}

///|
fn try_parse_edge_op(line : String, pos0 : Int) -> ParsedEdgeOp? {
  let n = line.length()
  let mut i = pos0
  while i < n && is_ws(line[i]) {
    i += 1
  }
  if i >= n {
    return None
  }

  // Bidirectional <--> or <-.-> or <==>
  if starts_with_at(line, i, "<-->") {
    i += 4
    let (lbl, ni) = parse_pipe_label(line, i)
    return Some({ style: BiArrow, label: lbl, rank: 2, next_pos: ni })
  }

  // Dotted arrow / link: -. label .-> or -.-> or -.-
  if starts_with_at(line, i, "-.") {
    i += 2
    if starts_with_at(line, i, "->") {
      let (lbl, ni) = parse_pipe_label(line, i + 2)
      return Some({ style: DottedArrow, label: lbl, rank: 1, next_pos: ni })
    }
    if i < n && line[i] == '-' {
      let (lbl, ni) = parse_pipe_label(line, i + 1)
      return Some({ style: DottedLink, label: lbl, rank: 1, next_pos: ni })
    }
    // Inline label `-. text .->`
    let lbl_start = i
    while i < n && !starts_with_at(line, i, ".->") && !starts_with_at(line, i, ".-") {
      i += 1
    }
    let lbl = strip_quotes(line[lbl_start:i].to_owned())
    if starts_with_at(line, i, ".->") {
      return Some({ style: DottedArrow, label: lbl, rank: 1, next_pos: i + 3 })
    }
    if starts_with_at(line, i, ".-") {
      return Some({ style: DottedLink, label: lbl, rank: 1, next_pos: i + 2 })
    }
    return None
  }

  // Thick arrow / link: ===> or == label ==> or ===
  if starts_with_at(line, i, "==") {
    let mut eqs = 0
    while i < n && line[i] == '=' {
      eqs += 1
      i += 1
    }
    if i < n && line[i] == '>' {
      let (lbl, ni) = parse_pipe_label(line, i + 1)
      return Some({ style: ThickArrow, label: lbl, rank: eqs, next_pos: ni })
    }
    if eqs >= 3 {
      let (lbl, ni) = parse_pipe_label(line, i)
      return Some({ style: ThickLink, label: lbl, rank: eqs, next_pos: ni })
    }
    // Inline `== text ==>`
    let lbl_start = i
    while i < n && !starts_with_at(line, i, "==>") && !starts_with_at(line, i, "===") {
      i += 1
    }
    let lbl = strip_quotes(line[lbl_start:i].to_owned())
    if starts_with_at(line, i, "==>") {
      return Some({ style: ThickArrow, label: lbl, rank: 2, next_pos: i + 3 })
    }
    if starts_with_at(line, i, "===") {
      return Some({ style: ThickLink, label: lbl, rank: 2, next_pos: i + 3 })
    }
    return None
  }

  // Solid arrow / link: -->, --->, ---, -- text -->
  if starts_with_at(line, i, "--") {
    let mut dashes = 0
    while i < n && line[i] == '-' {
      dashes += 1
      i += 1
    }
    if i < n && line[i] == '>' {
      let (lbl, ni) = parse_pipe_label(line, i + 1)
      return Some({ style: SolidArrow, label: lbl, rank: dashes, next_pos: ni })
    }
    if dashes >= 3 {
      let (lbl, ni) = parse_pipe_label(line, i)
      return Some({ style: OpenLink, label: lbl, rank: dashes, next_pos: ni })
    }
    // Inline `-- label -->` or `-- label ---`
    let lbl_start = i
    while i < n && !starts_with_at(line, i, "-->") && !starts_with_at(line, i, "---") {
      i += 1
    }
    let lbl = strip_quotes(line[lbl_start:i].to_owned())
    if starts_with_at(line, i, "-->") {
      return Some({ style: SolidArrow, label: lbl, rank: 2, next_pos: i + 3 })
    }
    if starts_with_at(line, i, "---") {
      return Some({ style: OpenLink, label: lbl, rank: 3, next_pos: i + 3 })
    }
  }
  None
}

///|
fn parse_pipe_label(line : String, pos0 : Int) -> (String, Int) {
  let n = line.length()
  let mut i = pos0
  while i < n && is_ws(line[i]) {
    i += 1
  }
  if i < n && line[i] == '|' {
    i += 1
    let start = i
    while i < n && line[i] != '|' {
      i += 1
    }
    let lbl = strip_quotes(line[start:i].to_owned())
    if i < n && line[i] == '|' {
      i += 1
    }
    (lbl, i)
  } else {
    ("", pos0)
  }
}

///|
fn parse_node_ref(
  fc : Flowchart,
  line : String,
  pos0 : Int,
  active_sg : Int,
) -> (Node?, Int) {
  let n = line.length()
  let mut i = pos0
  while i < n && is_ws(line[i]) {
    i += 1
  }
  if i >= n || !is_id_char(line[i]) {
    return (None, pos0)
  }
  let id_start = i
  while i < n && is_id_char(line[i]) {
    i += 1
  }
  let id = line[id_start:i].to_owned()
  let node = fc.ensure_node(id, active_sg)

  // Optional shape + label
  if starts_with_at(line, i, "([") {
    let (lbl, ni) = read_delimited_label(line, i + 2, "])")
    node.shape = Stadium
    node.label = lbl
    i = ni
  } else if starts_with_at(line, i, "[[") {
    let (lbl, ni) = read_delimited_label(line, i + 2, "]]")
    node.shape = Subroutine
    node.label = lbl
    i = ni
  } else if starts_with_at(line, i, "[(") {
    let (lbl, ni) = read_delimited_label(line, i + 2, ")]")
    node.shape = Cylinder
    node.label = lbl
    i = ni
  } else if starts_with_at(line, i, "[/") {
    let (lbl, ni) = read_delimited_label(line, i + 2, "/]")
    node.shape = Parallelogram
    node.label = lbl
    i = ni
  } else if i < n && line[i] == '[' {
    let (lbl, ni) = read_delimited_label(line, i + 1, "]")
    node.shape = Rect
    node.label = lbl
    i = ni
  } else if starts_with_at(line, i, "((") {
    let (lbl, ni) = read_delimited_label(line, i + 2, "))")
    node.shape = Circle
    node.label = lbl
    i = ni
  } else if i < n && line[i] == '(' {
    let (lbl, ni) = read_delimited_label(line, i + 1, ")")
    node.shape = RoundRect
    node.label = lbl
    i = ni
  } else if starts_with_at(line, i, "{{") {
    let (lbl, ni) = read_delimited_label(line, i + 2, "}}")
    node.shape = Hexagon
    node.label = lbl
    i = ni
  } else if i < n && line[i] == '{' {
    let (lbl, ni) = read_delimited_label(line, i + 1, "}")
    node.shape = Diamond
    node.label = lbl
    i = ni
  }

  // Optional :::className
  while starts_with_at(line, i, ":::") {
    i += 3
    let cstart = i
    while i < n && is_id_char(line[i]) {
      i += 1
    }
    if i > cstart {
      node.classes.push(line[cstart:i].to_owned())
    }
  }
  (Some(node), i)
}

///|
fn parse_node_group(
  fc : Flowchart,
  line : String,
  pos0 : Int,
  active_sg : Int,
) -> (Array[Node], Int) {
  let group : Array[Node] = []
  let mut pos = pos0
  while true {
    let (n_opt, next_pos) = parse_node_ref(fc, line, pos, active_sg)
    match n_opt {
      Some(node) => {
        group.push(node)
        pos = next_pos
        let n = line.length()
        let mut ws = pos
        while ws < n && is_ws(line[ws]) {
          ws += 1
        }
        if ws < n && line[ws] == '&' {
          pos = ws + 1
          continue
        }
        break
      }
      None => break
    }
  }
  (group, pos)
}

///|
fn split_lines(src : String) -> Array[String] {
  let lines : Array[String] = []
  let n = src.length()
  let mut start = 0
  for i = 0; i < n; i = i + 1 {
    if src[i] == '\n' || src[i] == ';' {
      lines.push(src[start:i].to_owned())
      start = i + 1
    }
  }
  if start < n {
    lines.push(src[start:n].to_owned())
  }
  lines
}

///|
fn split_ws_tokens(s : String) -> Array[String] {
  let out : Array[String] = []
  let n = s.length()
  let mut i = 0
  while i < n {
    while i < n && is_ws(s[i]) {
      i += 1
    }
    if i >= n {
      break
    }
    let start = i
    while i < n && !is_ws(s[i]) {
      i += 1
    }
    out.push(s[start:i].to_owned())
  }
  out
}

///|
pub fn parse_mermaid_flowchart(src : String) -> Flowchart {
  let fc = Flowchart::new(TD)
  let sg_stack : Array[Int] = []
  let lines = split_lines(src)

  for li = 0; li < lines.length(); li = li + 1 {
    let raw = trim_str(lines[li])
    if raw.length() == 0 || starts_with_at(raw, 0, "%%") {
      continue
    }

    // Header: flowchart TD / graph LR
    if starts_with_at(raw, 0, "flowchart ") || starts_with_at(raw, 0, "graph ") {
      let toks = split_ws_tokens(raw)
      if toks.length() >= 2 {
        fc.direction = parse_direction(toks[1])
      }
      continue
    }

    if starts_with_at(raw, 0, "direction ") {
      let toks = split_ws_tokens(raw)
      if toks.length() >= 2 && sg_stack.length() > 0 {
        let top = sg_stack[sg_stack.length() - 1]
        fc.subgraphs[top].direction = Some(parse_direction(toks[1]))
      }
      continue
    }

    if starts_with_at(raw, 0, "subgraph ") {
      let rest = trim_str(raw[9:raw.length()].to_owned())
      let mut sg_name = rest
      let mut sg_title = rest
      // Check `id [Title]`
      let mut bracket_pos = -1
      for k = 0; k < rest.length(); k = k + 1 {
        if rest[k] == '[' {
          bracket_pos = k
          break
        }
      }
      if bracket_pos > 0 {
        sg_name = trim_str(rest[0:bracket_pos].to_owned())
        let (title, _) = read_delimited_label(rest, bracket_pos + 1, "]")
        sg_title = title
      } else {
        sg_title = strip_quotes(rest)
        sg_name = sg_title
      }
      let parent_id = if sg_stack.length() > 0 {
        sg_stack[sg_stack.length() - 1]
      } else {
        -1
      }
      let sg_id = fc.subgraphs.length()
      let sg : Subgraph = {
        id: sg_id,
        name: sg_name,
        title: sg_title,
        parent_id,
        direction: None,
        node_ids: [],
        children: [],
      }
      fc.subgraphs.push(sg)
      if parent_id >= 0 {
        fc.subgraphs[parent_id].children.push(sg_id)
      }
      sg_stack.push(sg_id)
      continue
    }

    if raw == "end" {
      if sg_stack.length() > 0 {
        ignore(sg_stack.pop())
      }
      continue
    }

    if starts_with_at(raw, 0, "classDef ") {
      let rest = trim_str(raw[9:raw.length()].to_owned())
      let mut sp = 0
      while sp < rest.length() && !is_ws(rest[sp]) {
        sp += 1
      }
      let cname = rest[0:sp].to_owned()
      let cstyle = trim_str(rest[sp:rest.length()].to_owned())
      fc.class_defs.push({ name: cname, styles: cstyle })
      continue
    }

    if starts_with_at(raw, 0, "class ") {
      let toks = split_ws_tokens(raw[6:raw.length()].to_owned())
      if toks.length() >= 2 {
        let cls = toks[toks.length() - 1]
        let ids_str = toks[0]
        let mut s = 0
        for k = 0; k <= ids_str.length(); k = k + 1 {
          if k == ids_str.length() || ids_str[k] == ',' {
            let nid = trim_str(ids_str[s:k].to_owned())
            if nid.length() > 0 {
              match fc.node_map.get(nid) {
                Some(nd) => nd.classes.push(cls)
                None => ()
              }
            }
            s = k + 1
          }
        }
      }
      continue
    }

    if starts_with_at(raw, 0, "style ") ||
       starts_with_at(raw, 0, "linkStyle ") ||
       starts_with_at(raw, 0, "click ") {
      continue
    }

    // Node & chained edge statement: `A & B -->|lbl| C{x} -.-> D`
    let active_sg = if sg_stack.length() > 0 {
      sg_stack[sg_stack.length() - 1]
    } else {
      -1
    }
    let (first_grp, pos1) = parse_node_group(fc, raw, 0, active_sg)
    if first_grp.length() == 0 {
      continue
    }
    let mut prev_grp = first_grp
    let mut pos = pos1
    while true {
      match try_parse_edge_op(raw, pos) {
        None => break
        Some(eop) => {
          let (next_grp, pos2) = parse_node_group(
            fc,
            raw,
            eop.next_pos,
            active_sg,
          )
          if next_grp.length() == 0 {
            break
          }
          for si = 0; si < prev_grp.length(); si = si + 1 {
            for di = 0; di < next_grp.length(); di = di + 1 {
              fc.add_edge(
                prev_grp[si],
                next_grp[di],
                eop.style,
                eop.label,
                eop.rank,
              )
            }
          }
          prev_grp = next_grp
          pos = pos2
        }
      }
    }
  }
  fc
}
