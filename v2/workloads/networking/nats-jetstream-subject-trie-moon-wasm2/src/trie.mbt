///|
/// NATS wildcard subject-token trie (`*` single-token, `>` tail wildcard)
/// with queue-group round-robin routing and subscription pruning.

pub fn fnv1a_init() -> UInt64 {
  14695981039346656037UL
}

///|
pub fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
pub fn fnv1a_int(h : UInt64, v : Int) -> UInt64 {
  (h ^ v.to_uint64()) * 1099511628211UL
}

///|
pub fn fnv1a_string(h : UInt64, s : String) -> UInt64 {
  let mut acc = h
  for i = 0; i < s.length(); i = i + 1 {
    acc = (acc ^ s[i].to_int().to_uint64()) * 1099511628211UL
  }
  acc
}

///|
pub struct Subscription {
  sid : Int
  subject : String
  queue : String?
  mut delivered : Int
}

///|
pub struct TrieNode {
  children : @hashmap.HashMap[String, TrieNode]
  mut pwc_child : TrieNode?
  leaf_subs : Array[Subscription]
  fwc_subs : Array[Subscription]
}

///|
pub fn TrieNode::new() -> TrieNode {
  {
    children: @hashmap.HashMap([], capacity=8),
    pwc_child: None,
    leaf_subs: [],
    fwc_subs: [],
  }
}

///|
fn TrieNode::is_empty(self : TrieNode) -> Bool {
  self.children.length() == 0 &&
  self.pwc_child is None &&
  self.leaf_subs.length() == 0 &&
  self.fwc_subs.length() == 0
}

///|
pub fn split_subject_tokens(subj : String) -> Array[String]? {
  if subj.length() == 0 {
    return None
  }
  let tokens : Array[String] = []
  let mut start = 0
  let n = subj.length()
  for i = 0; i <= n; i = i + 1 {
    if i == n || subj[i] == '.' {
      if i == start {
        return None
      }
      let sb = StringBuilder(capacity=i - start)
      for k = start; k < i; k = k + 1 {
        let ch = subj[k].to_int()
        if ch <= 32 {
          return None
        }
        sb.write_char(Int::unsafe_to_char(ch))
      }
      let tok = sb.to_string()
      if tok.length() > 1 && (tok.contains("*") || tok.contains(">")) {
        return None
      }
      if tok == ">" && i != n {
        return None
      }
      tokens.push(tok)
      start = i + 1
    }
  }
  Some(tokens)
}

///|
pub struct SubjectTrie {
  root : TrieNode
  mut sub_count : Int
  mut rr_counter : Int
  queue_cursors : @hashmap.HashMap[String, Int]
}

///|
pub fn SubjectTrie::new() -> SubjectTrie {
  {
    root: TrieNode::new(),
    sub_count: 0,
    rr_counter: 0,
    queue_cursors: @hashmap.HashMap([], capacity=16),
  }
}

///|
pub fn SubjectTrie::subscribe(
  self : SubjectTrie,
  sid : Int,
  subject : String,
  queue : String?,
) -> Bool {
  match split_subject_tokens(subject) {
    None => false
    Some(tokens) => {
      let sub : Subscription = { sid, subject, queue, delivered: 0 }
      let mut node = self.root
      let n = tokens.length()
      for i = 0; i < n; i = i + 1 {
        let tok = tokens[i]
        if tok == ">" {
          node.fwc_subs.push(sub)
          self.sub_count = self.sub_count + 1
          return true
        } else if tok == "*" {
          match node.pwc_child {
            Some(c) => node = c
            None => {
              let c = TrieNode::new()
              node.pwc_child = Some(c)
              node = c
            }
          }
        } else {
          match node.children.get(tok) {
            Some(c) => node = c
            None => {
              let c = TrieNode::new()
              node.children.set(tok, c)
              node = c
            }
          }
        }
      }
      node.leaf_subs.push(sub)
      self.sub_count = self.sub_count + 1
      true
    }
  }
}

///|
fn remove_sid_from_list(list : Array[Subscription], sid : Int) -> Bool {
  let mut idx = -1
  for i = 0; i < list.length(); i = i + 1 {
    if list[i].sid == sid {
      idx = i
      break
    }
  }
  if idx >= 0 {
    let last = list.length() - 1
    if idx != last {
      list[idx] = list[last]
    }
    ignore(list.pop())
    true
  } else {
    false
  }
}

///|
fn unsubscribe_node(
  node : TrieNode,
  tokens : Array[String],
  depth : Int,
  sid : Int,
) -> Bool {
  if depth == tokens.length() {
    return remove_sid_from_list(node.leaf_subs, sid)
  }
  let tok = tokens[depth]
  if tok == ">" {
    return remove_sid_from_list(node.fwc_subs, sid)
  }
  if tok == "*" {
    match node.pwc_child {
      Some(child) => {
        let removed = unsubscribe_node(child, tokens, depth + 1, sid)
        if removed && child.is_empty() {
          node.pwc_child = None
        }
        removed
      }
      None => false
    }
  } else {
    match node.children.get(tok) {
      Some(child) => {
        let removed = unsubscribe_node(child, tokens, depth + 1, sid)
        if removed && child.is_empty() {
          node.children.remove(tok)
        }
        removed
      }
      None => false
    }
  }
}

///|
pub fn SubjectTrie::unsubscribe(
  self : SubjectTrie,
  sid : Int,
  subject : String,
) -> Bool {
  match split_subject_tokens(subject) {
    None => false
    Some(tokens) =>
      if unsubscribe_node(self.root, tokens, 0, sid) {
        self.sub_count = self.sub_count - 1
        true
      } else {
        false
      }
  }
}

///|
fn collect_matches(
  node : TrieNode,
  tokens : Array[String],
  depth : Int,
  out : Array[Subscription],
) -> Unit {
  for i = 0; i < node.fwc_subs.length(); i = i + 1 {
    out.push(node.fwc_subs[i])
  }
  if depth == tokens.length() {
    for i = 0; i < node.leaf_subs.length(); i = i + 1 {
      out.push(node.leaf_subs[i])
    }
    return
  }
  let tok = tokens[depth]
  match node.children.get(tok) {
    Some(child) => collect_matches(child, tokens, depth + 1, out)
    None => ()
  }
  match node.pwc_child {
    Some(pwc) => collect_matches(pwc, tokens, depth + 1, out)
    None => ()
  }
}

///|
pub fn SubjectTrie::match_subject(
  self : SubjectTrie,
  subject : String,
) -> Array[Subscription] {
  let raw : Array[Subscription] = []
  match split_subject_tokens(subject) {
    None => return raw
    Some(tokens) => {
      // Disallow wildcards in published concrete subject
      for i = 0; i < tokens.length(); i = i + 1 {
        if tokens[i] == "*" || tokens[i] == ">" {
          return raw
        }
      }
      collect_matches(self.root, tokens, 0, raw)
    }
  }
  // Resolve queue groups: deliver to all non-queued subs and 1 per queue group
  let selected : Array[Subscription] = []
  let queues : @hashmap.HashMap[String, Array[Subscription]] = @hashmap.HashMap(
    [],
    capacity=8,
  )
  let qnames : Array[String] = []
  for i = 0; i < raw.length(); i = i + 1 {
    let s = raw[i]
    match s.queue {
      None => {
        s.delivered = s.delivered + 1
        selected.push(s)
      }
      Some(q) =>
        match queues.get(q) {
          Some(arr) => arr.push(s)
          None => {
            queues.set(q, [s])
            qnames.push(q)
          }
        }
    }
  }
  for q = 0; q < qnames.length(); q = q + 1 {
    let qname = qnames[q]
    match queues.get(qname) {
      Some(candidates) =>
        if candidates.length() > 0 {
          let cur = match self.queue_cursors.get(qname) {
            Some(v) => v
            None => self.rr_counter
          }
          let pick = cur % candidates.length()
          self.queue_cursors.set(qname, cur + 1)
          self.rr_counter = self.rr_counter + 1
          candidates[pick].delivered = candidates[pick].delivered + 1
          selected.push(candidates[pick])
        }
      None => ()
    }
  }
  selected
}
