// Segment Trie Route Table for OpenAPI 3.1 Path Templates
// Supports static segments > compound template segments ({file}.{ext}) > param segments ({id})

pub(all) struct CompoundEdge {
  param1 : String
  literal_sep : String
  param2 : String
  child : RouteNode
}

pub(all) struct ParamEdge {
  param_name : String
  child : RouteNode
}

pub(all) struct RouteNode {
  static_children : Map[String, RouteNode]
  compound_children : Array[CompoundEdge]
  mut param_child : ParamEdge?
  ops : Array[OperationSpec]
}

pub fn RouteNode::new() -> RouteNode {
  {
    static_children: Map::new(),
    compound_children: [],
    param_child: None,
    ops: [],
  }
}

pub(all) struct RouteTrie {
  root : RouteNode
  mut total_routes : Int
}

pub fn RouteTrie::new() -> RouteTrie {
  { root: RouteNode::new(), total_routes: 0 }
}

fn split_path_segments(path : String) -> Array[String] {
  let raw = split_char(path, 47) // '/'
  let out : Array[String] = []
  for i = 0; i < raw.length(); i = i + 1 {
    if raw[i].length() > 0 {
      out.push(raw[i])
    }
  }
  out
}

// Parse segment like "{file}.{ext}" into (param1, sep, param2)
fn parse_compound_segment(seg : String) -> (String, String, String)? {
  let n = seg.length()
  if n < 7 || seg.code_unit_at(0).to_int() != 123 || seg.code_unit_at(n - 1).to_int() != 125 {
    return None
  }
  let close1 = index_of_char(seg, 125) // '}'
  if close1 <= 1 || close1 == n - 1 {
    return None
  }
  let rest = str_slice(seg, close1 + 1, n)
  let open2 = index_of_char(rest, 123) // '{'
  if open2 <= 0 {
    return None
  }
  let p1 = str_slice(seg, 1, close1)
  let sep = str_slice(rest, 0, open2)
  let p2 = str_slice(rest, open2 + 1, rest.length() - 1)
  if p1.length() == 0 || p2.length() == 0 {
    return None
  }
  Some((p1, sep, p2))
}

fn parse_simple_param(seg : String) -> String? {
  let n = seg.length()
  if n >= 3 && seg.code_unit_at(0).to_int() == 123 && seg.code_unit_at(n - 1).to_int() == 125 {
    let inner = str_slice(seg, 1, n - 1)
    if index_of_char(inner, 123) < 0 && index_of_char(inner, 125) < 0 {
      return Some(inner)
    }
  }
  None
}

pub fn RouteTrie::add_route(
  self : RouteTrie,
  template : String,
  op : OperationSpec,
) -> Unit {
  let segs = split_path_segments(template)
  let mut cur = self.root
  for i = 0; i < segs.length(); i = i + 1 {
    let seg = segs[i]
    match parse_simple_param(seg) {
      Some(pname) =>
        match cur.param_child {
          Some(pe) => cur = pe.child
          None => {
            let nxt = RouteNode::new()
            cur.param_child = Some({ param_name: pname, child: nxt })
            cur = nxt
          }
        }
      None =>
        match parse_compound_segment(seg) {
          Some((p1, sep, p2)) => {
            let mut found : RouteNode? = None
            for k = 0; k < cur.compound_children.length(); k = k + 1 {
              let ce = cur.compound_children[k]
              if ce.param1 == p1 && ce.literal_sep == sep && ce.param2 == p2 {
                found = Some(ce.child)
                break
              }
            }
            match found {
              Some(nxt) => cur = nxt
              None => {
                let nxt = RouteNode::new()
                cur.compound_children.push({
                  param1: p1,
                  literal_sep: sep,
                  param2: p2,
                  child: nxt,
                })
                cur = nxt
              }
            }
          }
          None =>
            match cur.static_children.get(seg) {
              Some(nxt) => cur = nxt
              None => {
                let nxt = RouteNode::new()
                cur.static_children.set(seg, nxt)
                cur = nxt
              }
            }
        }
    }
  }
  cur.ops.push(op)
  self.total_routes = self.total_routes + 1
}

pub(all) enum RouteMatch {
  Matched(OperationSpec, Map[String, String])
  MethodNotAllowed(Int) // allowed method bitmask
  NotFound
}

fn match_dfs(
  node : RouteNode,
  segs : Array[String],
  idx : Int,
  params : Map[String, String],
) -> RouteNode? {
  if idx == segs.length() {
    if node.ops.length() > 0 {
      return Some(node)
    }
    return None
  }
  let seg = segs[idx]

  // Priority 1: exact static segment match
  match node.static_children.get(seg) {
    Some(child) =>
      match match_dfs(child, segs, idx + 1, params) {
        Some(leaf) => return Some(leaf)
        None => ()
      }
    None => ()
  }

  // Priority 2: compound template segment ({file}.{ext})
  for i = 0; i < node.compound_children.length(); i = i + 1 {
    let ce = node.compound_children[i]
    if ce.literal_sep.length() == 1 {
      let sep_ch = ce.literal_sep.code_unit_at(0).to_int()
      let pos = last_index_of_char(seg, sep_ch)
      if pos > 0 && pos < seg.length() - 1 {
        let v1 = str_slice(seg, 0, pos)
        let v2 = str_slice(seg, pos + 1, seg.length())
        params.set(ce.param1, v1)
        params.set(ce.param2, v2)
        match match_dfs(ce.child, segs, idx + 1, params) {
          Some(leaf) => return Some(leaf)
          None => {
            params.remove(ce.param1)
            params.remove(ce.param2)
          }
        }
      }
    }
  }

  // Priority 3: single parameter segment ({param})
  match node.param_child {
    Some(pe) => {
      params.set(pe.param_name, seg)
      match match_dfs(pe.child, segs, idx + 1, params) {
        Some(leaf) => return Some(leaf)
        None => params.remove(pe.param_name)
      }
    }
    None => ()
  }

  None
}

pub fn RouteTrie::match_request(
  self : RouteTrie,
  method_ : HttpMethod,
  raw_path : String,
) -> RouteMatch {
  let segs = split_path_segments(raw_path)
  let params : Map[String, String] = Map::new()
  match match_dfs(self.root, segs, 0, params) {
    None => NotFound
    Some(leaf) => {
      let mut allowed_mask = 0
      for i = 0; i < leaf.ops.length(); i = i + 1 {
        let op = leaf.ops[i]
        allowed_mask = allowed_mask | op.method_.to_bit()
        if op.method_ == method_ {
          return Matched(op, params)
        }
      }
      MethodNotAllowed(allowed_mask)
    }
  }
}
