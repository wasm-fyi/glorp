module main

__global (
    inputs []int
    rev_start []int
    reverse_next []int
    reverse_edge []int
    visited []int
    component_label []int
    vertex_stack []int
    edge_stack []int
    finish_order []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Finds strongly connected package dependency groups using iterative post-order traversal and a compressed transpose.
@[export: 'benchmark']
fn benchmark() int {
    if inputs.len == 0 {
        inputs = []int{len: 2048, init: 0}
    }
    if rev_start.len == 0 {
        rev_start = []int{len: 513, init: 0}
    }
    if reverse_next.len == 0 {
        reverse_next = []int{len: 513, init: 0}
    }
    if reverse_edge.len == 0 {
        reverse_edge = []int{len: 2048, init: 0}
    }
    if visited.len == 0 {
        visited = []int{len: 512, init: 0}
    }
    if component_label.len == 0 {
        component_label = []int{len: 512, init: 0}
    }
    if vertex_stack.len == 0 {
        vertex_stack = []int{len: 512, init: 0}
    }
    if edge_stack.len == 0 {
        edge_stack = []int{len: 512, init: 0}
    }
    if finish_order.len == 0 {
        finish_order = []int{len: 512, init: 0}
    }
  mut digest := 17
  mut repository := 0
  for repository < 24 {
    mut vertex := 0
    for vertex <= 512 {
      rev_start[vertex] = 0
      vertex = vertex + 1
    }
    vertex = 0
    for vertex < 512 {
      visited[vertex] = 0
      component_label[vertex] = 0
      mut j := 0
      for j < 4 {
        mut target := (vertex / 32) * 32 + (vertex * (j + 3) + j * 17 + repository * 11) % 32
        if j == 3 && vertex < 480 && (vertex + repository) % 19 == 0 {
          target = target + 32
        }
        inputs[vertex * 4 + j] = target
        rev_start[target + 1] = rev_start[target + 1] + 1
        j = j + 1
      }
      vertex = vertex + 1
    }
    vertex = 0
    for vertex < 512 {
      rev_start[vertex + 1] = rev_start[vertex + 1] + rev_start[vertex]
      reverse_next[vertex] = rev_start[vertex]
      vertex = vertex + 1
    }
    mut edge := 0
    for edge < 2048 {
      mut target := inputs[edge]
      mut slot := reverse_next[target]
      reverse_edge[slot] = edge / 4
      reverse_next[target] = slot + 1
      edge = edge + 1
    }
    mut finished := 0
    mut root := 0
    for root < 512 {
      if visited[root] == 0 {
        visited[root] = 1
        vertex_stack[0] = root
        edge_stack[0] = 0
        mut depth := 1
        for depth > 0 {
          vertex = vertex_stack[depth - 1]
          mut probe := edge_stack[depth - 1]
          if probe == 4 {
            finish_order[finished] = vertex
            finished = finished + 1
            depth = depth - 1
          } else {
            edge_stack[depth - 1] = probe + 1
            mut target := inputs[vertex * 4 + probe]
            if visited[target] == 0 {
              visited[target] = 1
              vertex_stack[depth] = target
              edge_stack[depth] = 0
              depth = depth + 1
            }
          }
        }
      }
      root = root + 1
    }
    mut group := 1
    for finished > 0 {
      finished = finished - 1
      root = finish_order[finished]
      if component_label[root] == 0 {
        component_label[root] = group
        vertex_stack[0] = root
        mut depth := 1
        mut size := 0
        mut smallest := root
        for depth > 0 {
          depth = depth - 1
          vertex = vertex_stack[depth]
          size = size + 1
          if vertex < smallest {
            smallest = vertex
          }
          edge = rev_start[vertex]
          mut limit := rev_start[vertex + 1]
          for edge < limit {
            mut target := reverse_edge[edge]
            if component_label[target] == 0 {
              component_label[target] = group
              vertex_stack[depth] = target
              depth = depth + 1
            }
            edge = edge + 1
          }
        }
        component_label[smallest] = 512 + size * 1024
        group = group + 1
      }
    }
    vertex = 0
    for vertex < 512 {
      if component_label[vertex] > 512 {
        mut encoded := component_label[vertex]
        digest = mix(digest, vertex)
        digest = mix(digest, encoded / 1024)
      }
      vertex = vertex + 1
    }
    repository = repository + 1
  }
  return digest
}
