package main

inputs: [2048]i32
rev_start: [513]i32
reverse_next: [513]i32
reverse_edge: [2048]i32
visited: [512]i32
component_label: [512]i32
vertex_stack: [512]i32
edge_stack: [512]i32
finish_order: [512]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Finds strongly connected package dependency groups using iterative post-order traversal and a compressed transpose.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  repository: i32 = 0
  for (repository < 24) {
    vertex: i32 = 0
    for (vertex <= 512) {
      rev_start[vertex] = 0
      vertex = vertex + 1
    }
    vertex = 0
    for (vertex < 512) {
      visited[vertex] = 0
      component_label[vertex] = 0
      j: i32 = 0
      for (j < 4) {
        target: i32 = (vertex / 32) * 32 + (vertex * (j + 3) + j * 17 + repository * 11) % 32
        if (j == 3 && vertex < 480 && (vertex + repository) % 19 == 0) {
          target = target + 32
        }
        inputs[vertex * 4 + j] = target
        rev_start[target + 1] = rev_start[target + 1] + 1
        j = j + 1
      }
      vertex = vertex + 1
    }
    vertex = 0
    for (vertex < 512) {
      rev_start[vertex + 1] = rev_start[vertex + 1] + rev_start[vertex]
      reverse_next[vertex] = rev_start[vertex]
      vertex = vertex + 1
    }
    edge: i32 = 0
    for (edge < 2048) {
      target: i32 = inputs[edge]
      slot: i32 = reverse_next[target]
      reverse_edge[slot] = edge / 4
      reverse_next[target] = slot + 1
      edge = edge + 1
    }
    finished: i32 = 0
    root: i32 = 0
    for (root < 512) {
      if (visited[root] == 0) {
        visited[root] = 1
        vertex_stack[0] = root
        edge_stack[0] = 0
        depth: i32 = 1
        for (depth > 0) {
          vertex = vertex_stack[depth - 1]
          probe: i32 = edge_stack[depth - 1]
          if (probe == 4) {
            finish_order[finished] = vertex
            finished = finished + 1
            depth = depth - 1
          } else {
            edge_stack[depth - 1] = probe + 1
            target: i32 = inputs[vertex * 4 + probe]
            if (visited[target] == 0) {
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
    group: i32 = 1
    for (finished > 0) {
      finished = finished - 1
      root = finish_order[finished]
      if (component_label[root] == 0) {
        component_label[root] = group
        vertex_stack[0] = root
        depth: i32 = 1
        size: i32 = 0
        smallest: i32 = root
        for (depth > 0) {
          depth = depth - 1
          vertex = vertex_stack[depth]
          size = size + 1
          if (vertex < smallest) {
            smallest = vertex
          }
          edge = rev_start[vertex]
          limit: i32 = rev_start[vertex + 1]
          for (edge < limit) {
            target: i32 = reverse_edge[edge]
            if (component_label[target] == 0) {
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
    for (vertex < 512) {
      if (component_label[vertex] > 512) {
        encoded: i32 = component_label[vertex]
        digest = mix(digest, vertex)
        digest = mix(digest, encoded / 1024)
      }
      vertex = vertex + 1
    }
    repository = repository + 1
  }
  return digest
}
