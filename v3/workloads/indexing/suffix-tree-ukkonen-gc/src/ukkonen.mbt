// Ukkonen's O(n) online Suffix Tree construction on WasmGC

fn make_node(
  tree : SuffixTree,
  start : Int,
  end : EdgeEnd,
  suffix_link : STNode?,
) -> STNode {
  let id = tree.next_id
  tree.next_id += 1
  STNode::new(id, start, end, suffix_link)
}

fn walk_down(tree : SuffixTree, curr : STNode) -> Bool {
  let elen = curr.edge_len()
  if tree.active.length >= elen {
    tree.active.edge += elen
    tree.active.length -= elen
    tree.active.node = curr
    return true
  }
  false
}

fn extend_pos(tree : SuffixTree, pos : Int) -> Unit {
  // Rule 1: extend all existing leaves in O(1)
  tree.leaf_end.val = pos
  tree.remaining += 1

  let mut last_new_node : STNode? = None

  while tree.remaining > 0 {
    if tree.active.length == 0 {
      tree.active.edge = pos
    }
    let ch = tree.text[tree.active.edge]
    match tree.active.node.find_child(ch) {
      None => {
        // Rule 2: create new leaf edge from active_node
        let leaf = make_node(tree, pos, Leaf(tree.leaf_end), None)
        tree.active.node.set_child(ch, leaf)
        match last_new_node {
          Some(prev) => {
            prev.suffix_link = Some(tree.active.node)
            last_new_node = None
          }
          None => ()
        }
      }
      Some(next) => {
        if walk_down(tree, next) {
          continue
        }
        // Rule 3: current character already on the edge
        let next_ch = tree.text[next.start + tree.active.length]
        if next_ch == tree.text[pos] {
          match last_new_node {
            Some(prev) => {
              if tree.active.node.id != tree.root.id {
                prev.suffix_link = Some(tree.active.node)
                last_new_node = None
              }
            }
            None => ()
          }
          tree.active.length += 1
          break
        }

        // Rule 2 (edge split): split `next` into internal `split` + leaf
        let split_end = next.start + tree.active.length - 1
        let split = make_node(
          tree,
          next.start,
          Fixed(split_end),
          Some(tree.root),
        )
        tree.active.node.set_child(ch, split)

        let leaf = make_node(tree, pos, Leaf(tree.leaf_end), None)
        split.set_child(tree.text[pos], leaf)

        // Shorten existing child `next`
        let updated_next : STNode = {
          id: next.id,
          start: next.start + tree.active.length,
          end: next.end,
          suffix_link: next.suffix_link,
          children: next.children,
          suffix_idx: next.suffix_idx,
          leaf_count: next.leaf_count,
          doc_mask: next.doc_mask,
        }
        split.set_child(tree.text[updated_next.start], updated_next)

        match last_new_node {
          Some(prev) => prev.suffix_link = Some(split)
          None => ()
        }
        last_new_node = Some(split)
      }
    }

    tree.remaining -= 1
    if tree.active.node.id == tree.root.id && tree.active.length > 0 {
      tree.active.length -= 1
      tree.active.edge = pos - tree.remaining + 1
    } else if tree.active.node.id != tree.root.id {
      match tree.active.node.suffix_link {
        Some(link) => tree.active.node = link
        None => tree.active.node = tree.root
      }
    }
  }
}

fn doc_id_for_suffix(doc_ends : Array[Int], sidx : Int) -> Int {
  for d = 0; d < doc_ends.length(); d = d + 1 {
    if sidx <= doc_ends[d] {
      return d
    }
  }
  0
}

fn finalize_dfs(
  tree : SuffixTree,
  node : STNode,
  label_height : Int,
) -> (Int, Int) {
  if node.children.length() == 0 {
    let sidx = tree.text.length() - label_height
    node.suffix_idx = sidx
    node.leaf_count = 1
    let did = doc_id_for_suffix(tree.doc_ends, sidx)
    node.doc_mask = 1 << did
    return (1, node.doc_mask)
  }
  let mut leaves = 0
  let mut mask = 0
  for i = 0; i < node.children.length(); i = i + 1 {
    let child = node.children[i].target
    let (lc, dm) = finalize_dfs(tree, child, label_height + child.edge_len())
    leaves += lc
    mask = mask | dm
  }
  node.leaf_count = leaves
  node.doc_mask = mask
  (leaves, mask)
}

pub fn SuffixTree::build(
  text : Array[Int],
  doc_ends : Array[Int],
) -> SuffixTree {
  let leaf_end : Ref[Int] = { val: -1 }
  let root = STNode::new(0, -1, Fixed(-1), None)
  let tree : SuffixTree = {
    text,
    root,
    leaf_end,
    remaining: 0,
    active: { node: root, edge: -1, length: 0 },
    next_id: 1,
    doc_ends,
  }
  for i = 0; i < text.length(); i = i + 1 {
    extend_pos(tree, i)
  }
  let _ = finalize_dfs(tree, tree.root, 0)
  tree
}
