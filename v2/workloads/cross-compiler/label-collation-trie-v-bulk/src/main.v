module main

__global (
    children []int
    counts []int
    letters []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Builds a counted radix trie for inventory label collation and answers observed-prefix queries.
@[export: 'benchmark']
fn benchmark() int {
    if children.len == 0 {
        children = []int{len: 131072, init: 0}
    }
    if counts.len == 0 {
        counts = []int{len: 8192, init: 0}
    }
    if letters.len == 0 {
        letters = []int{len: 15, init: 0}
    }
  mut digest := 17
  mut depot := 0
  for depot < 12 {
    mut pos := 0
    for pos < 131072 {
      children[pos] = 0
      pos = pos + 1
    }
    mut item := 0
    mut next_node := 1
    for item < 512 {
      mut length := 5 + (item * 17 + depot) % 8
      pos = 0
      for pos < length {
        mut symbol := ((item / 11) * (pos + 7) * 13 + item * (19 + pos) + depot * 5) % 16
        if pos < 3 {
          symbol = ((item / 19) * (pos + 7) + depot * 3) % 16
        }
        letters[pos] = symbol
        pos = pos + 1
      }
      mut node_id := 0
      pos = 0
      for pos < length {
        mut edge := node_id * 16 + letters[pos]
        mut child := children[edge]
        if child == 0 {
          child = next_node
          next_node = next_node + 1
          children[edge] = child
          counts[child] = 0
        }
        counts[child] = counts[child] + 1
        node_id = child
        pos = pos + 1
      }
      node_id = 0
      pos = 0
      for pos < length - 2 {
        node_id = children[node_id * 16 + letters[pos]]
        digest = mix(digest, counts[node_id])
        pos = pos + 1
      }
      item = item + 1
    }
    digest = mix(digest, next_node)
    depot = depot + 1
  }
  return digest
}
