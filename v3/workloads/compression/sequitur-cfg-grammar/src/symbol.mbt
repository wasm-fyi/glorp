// ============================================================================
// WasmGC Doubly-Linked Symbol Guard Rings & Rule Structures for Sequitur
// ============================================================================

priv struct Rule {
  id : Int
  mut count : Int
  mut alive : Bool
  mut guard_node : SymNode?
}

priv struct SymNode {
  uid : Int
  is_guard : Bool
  is_nonterminal : Bool
  val : Int               // byte 0..255 if terminal, rule.id if nonterminal
  rule_ref : Rule?        // Some(rule) if nonterminal OR guard
  mut prev : SymNode?
  mut next : SymNode?
}

fn SymNode::new_guard(uid : Int, r : Rule) -> SymNode {
  let g : SymNode = {
    uid,
    is_guard: true,
    is_nonterminal: false,
    val: -1,
    rule_ref: Some(r),
    prev: None,
    next: None,
  }
  g.prev = Some(g)
  g.next = Some(g)
  r.guard_node = Some(g)
  g
}

fn SymNode::new_terminal(uid : Int, b : Int) -> SymNode {
  {
    uid,
    is_guard: false,
    is_nonterminal: false,
    val: b,
    rule_ref: None,
    prev: None,
    next: None,
  }
}

fn SymNode::new_nonterminal(uid : Int, r : Rule) -> SymNode {
  {
    uid,
    is_guard: false,
    is_nonterminal: true,
    val: r.id,
    rule_ref: Some(r),
    prev: None,
    next: None,
  }
}

fn SymNode::sym_code(self : SymNode) -> Int {
  if self.is_nonterminal {
    256 + self.val
  } else {
    self.val
  }
}

fn digram_key(a : SymNode, b : SymNode) -> Int64 {
  (a.sym_code().to_int64() << 32) | (b.sym_code().to_int64() & 0xffffffffL)
}
