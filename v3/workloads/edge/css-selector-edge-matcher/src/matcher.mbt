// CSS Selectors Level 4 DOM matching engine using WasmGC compound chains & element stack

fn match_nth_an_plus_b(a : Int, b : Int, one_based_index : Int) -> Bool {
  if a == 0 {
    one_based_index == b
  } else {
    let diff = one_based_index - b
    if a > 0 {
      diff >= 0 && diff % a == 0
    } else {
      diff <= 0 && diff % a == 0
    }
  }
}

fn str_eq(a : String, b : String, ci : Bool) -> Bool {
  if ci {
    a.to_lower() == b.to_lower()
  } else {
    a == b
  }
}

fn str_contains(hay : String, needle : String, ci : Bool) -> Bool {
  let h = if ci { hay.to_lower() } else { hay }
  let n = if ci { needle.to_lower() } else { needle }
  h.contains(n)
}

fn str_starts_with(hay : String, prefix : String, ci : Bool) -> Bool {
  let h = if ci { hay.to_lower() } else { hay }
  let p = if ci { prefix.to_lower() } else { prefix }
  h.has_prefix(p)
}

fn str_ends_with(hay : String, suffix : String, ci : Bool) -> Bool {
  let h = if ci { hay.to_lower() } else { hay }
  let s = if ci { suffix.to_lower() } else { suffix }
  h.has_suffix(s)
}

fn match_attr(node : DomNode, name : String, op : AttrOp, val : String, ci : Bool) -> Bool {
  match node.attrs.get(name) {
    None => false
    Some(actual) =>
      match op {
        Exists => true
        Exact => str_eq(actual, val, ci)
        Includes => {
          if val == "" {
            return false
          }
          let parts = actual.split(" ")
          let mut found = false
          for p in parts {
            if str_eq(p.to_owned(), val, ci) {
              found = true
              break
            }
          }
          found
        }
        DashMatch => str_eq(actual, val, ci) || str_starts_with(actual, val + "-", ci)
        Prefix => val != "" && str_starts_with(actual, val, ci)
        Suffix => val != "" && str_ends_with(actual, val, ci)
        Substring => val != "" && str_contains(actual, val, ci)
      }
  }
}

fn match_selector_list(node : DomNode, list : Array[ComplexSelector]) -> Bool {
  for i = 0; i < list.length(); i = i + 1 {
    if match_complex(node, list[i]) {
      return true
    }
  }
  false
}

fn has_descendant_match(node : DomNode, list : Array[ComplexSelector]) -> Bool {
  let stack : Array[DomNode] = []
  for i = 0; i < node.children.length(); i = i + 1 {
    stack.push(node.children[i])
  }
  while stack.length() > 0 {
    let cur = stack.pop().unwrap()
    if match_selector_list(cur, list) {
      return true
    }
    for i = 0; i < cur.children.length(); i = i + 1 {
      stack.push(cur.children[i])
    }
  }
  false
}

fn filtered_child_position(node : DomNode, of_list : Array[ComplexSelector], from_end : Bool) -> Int? {
  match node.parent {
    None => None
    Some(p) => {
      let mut pos = 0
      if !from_end {
        for i = 0; i < p.children.length(); i = i + 1 {
          let sib = p.children[i]
          if match_selector_list(sib, of_list) {
            pos = pos + 1
            if sib.node_id == node.node_id {
              return Some(pos)
            }
          }
        }
      } else {
        let mut i = p.children.length() - 1
        while i >= 0 {
          let sib = p.children[i]
          if match_selector_list(sib, of_list) {
            pos = pos + 1
            if sib.node_id == node.node_id {
              return Some(pos)
            }
          }
          i = i - 1
        }
      }
      None
    }
  }
}

fn match_pseudo(node : DomNode, pseudo : PseudoClass) -> Bool {
  match pseudo {
    Root => node.parent is None
    Empty => node.children.length() == 0 && !node.has_text
    Disabled => node.is_disabled
    Enabled => (node.tag == "input" || node.tag == "button" || node.tag == "select") && !node.is_disabled
    Checked => node.is_checked
    FirstChild => node.parent is Some(_) && node.child_index == 0
    LastChild => node.parent is Some(_) && node.child_index + 1 == node.sibling_count
    OnlyChild => node.parent is Some(_) && node.sibling_count == 1
    FirstOfType => node.parent is Some(_) && node.type_index == 0
    LastOfType => node.parent is Some(_) && node.type_index + 1 == node.type_count
    NthChild(expr) =>
      match expr.of_list {
        None => node.parent is Some(_) && match_nth_an_plus_b(expr.a, expr.b, node.child_index + 1)
        Some(list) =>
          match filtered_child_position(node, list, false) {
            Some(pos) => match_nth_an_plus_b(expr.a, expr.b, pos)
            None => false
          }
      }
    NthLastChild(expr) =>
      match expr.of_list {
        None =>
          node.parent is Some(_) &&
          match_nth_an_plus_b(expr.a, expr.b, node.sibling_count - node.child_index)
        Some(list) =>
          match filtered_child_position(node, list, true) {
            Some(pos) => match_nth_an_plus_b(expr.a, expr.b, pos)
            None => false
          }
      }
    NthOfType(expr) =>
      node.parent is Some(_) && match_nth_an_plus_b(expr.a, expr.b, node.type_index + 1)
    NthLastOfType(expr) =>
      node.parent is Some(_) &&
      match_nth_an_plus_b(expr.a, expr.b, node.type_count - node.type_index)
    Is(list) | Where(list) => match_selector_list(node, list)
    Not(list) => !match_selector_list(node, list)
    Has(list) => has_descendant_match(node, list)
  }
}

fn match_simple(node : DomNode, simple : SimpleSelector) -> Bool {
  match simple {
    Universal => true
    Type(t) => node.tag == t
    Id(id) => node.dom_id == id
    Class(c) => {
      for i = 0; i < node.classes.length(); i = i + 1 {
        if node.classes[i] == c {
          return true
        }
      }
      false
    }
    Attr(name, op, val, ci) => match_attr(node, name, op, val, ci)
    Pseudo(p) => match_pseudo(node, p)
  }
}

pub fn match_compound(node : DomNode, comp : CompoundSelector) -> Bool {
  for i = 0; i < comp.simples.length(); i = i + 1 {
    if !match_simple(node, comp.simples[i]) {
      return false
    }
  }
  true
}

// Tail-recursive right-to-left complex selector matcher over compound chain
fn match_chain_at(node : DomNode, sel : ComplexSelector, link_idx : Int) -> Bool {
  let target_comp = if link_idx == 0 {
    sel.head
  } else {
    sel.links[link_idx - 1].compound
  }
  if !match_compound(node, target_comp) {
    return false
  }
  if link_idx == 0 {
    return true
  }
  let comb = sel.links[link_idx - 1].combinator
  let next_idx = link_idx - 1
  match comb {
    Child =>
      match node.parent {
        None => false
        Some(p) => match_chain_at(p, sel, next_idx)
      }
    Descendant => {
      let mut cur = node.parent
      while cur is Some(p) {
        if match_chain_at(p, sel, next_idx) {
          return true
        }
        cur = p.parent
      }
      false
    }
    NextSibling =>
      match node.parent {
        None => false
        Some(p) =>
          if node.child_index == 0 {
            false
          } else {
            match_chain_at(p.children[node.child_index - 1], sel, next_idx)
          }
      }
    SubsequentSibling =>
      match node.parent {
        None => false
        Some(p) => {
          let mut i = node.child_index - 1
          while i >= 0 {
            if match_chain_at(p.children[i], sel, next_idx) {
              return true
            }
            i = i - 1
          }
          false
        }
      }
  }
}

pub fn match_complex(node : DomNode, sel : ComplexSelector) -> Bool {
  match_chain_at(node, sel, sel.links.length())
}

pub fn query_selector_all(
  nodes : Array[DomNode],
  list : Array[ComplexSelector],
) -> (Array[DomNode], UInt64) {
  let matched : Array[DomNode] = []
  let seen : @hashset.HashSet[Int] = @hashset.HashSet([])
  let mut spec_acc : UInt64 = 0UL
  for n = 0; n < nodes.length(); n = n + 1 {
    let node = nodes[n]
    let mut best_spec = Specificity::zero()
    let mut hit = false
    for s = 0; s < list.length(); s = s + 1 {
      let sel = list[s]
      if match_complex(node, sel) {
        hit = true
        best_spec = Specificity::max(best_spec, complex_specificity(sel))
      }
    }
    if hit && !seen.contains(node.node_id) {
      seen.insert(node.node_id)
      matched.push(node)
      spec_acc = spec_acc ^ best_spec.pack()
    }
  }
  (matched, spec_acc)
}
