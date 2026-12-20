module workload;

// Fold benchmark outputs in the same order as the independent model.
private int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}

// Builds a deterministic Huffman tree for telemetry symbols and traverses its emitted prefix codes.
private int[128] weights;
private int[128] parent_node;
private int[128] left_child;
private int[128] right_child;
private int[128] active;
private int[64] path_bits;
private int[1024] symbols;
pragma(inline, false) private void resetWorkingSet() {
    active[] = 0;
    weights[] = 0;
    parent_node[] = 0;
}

extern(C) int benchmark() {
  int digest = 17;
  int segment = 0;
  while (segment < 30) {
    resetWorkingSet();
    int i = 128;
    i = 0;
    while (i < 1024) {
      int symbol = (i * 71 + segment * 17 + (i / 19) * 13) % 64;
      if (i % 7 < 4) {
        symbol = (i * 3 + segment * 11 + (i / 13) * 17) % 19;
      }
      symbols[i] = symbol;
      weights[symbol] = weights[symbol] + 1;
      active[symbol] = 1;
      i = i + 1;
    }
    int used = 64;
    int creating = 1;
    int root = 0;
    while (creating > 0) {
      int first = 128;
      int second = 128;
      int first_cost = 2048;
      int second_cost = 2048;
      i = 0;
      while (i < used) {
        if (active[i] == 1) {
          int cost = weights[i];
          if (cost < first_cost) {
            second_cost = first_cost;
            second = first;
            first_cost = cost;
            first = i;
          } else if (cost < second_cost) {
            second_cost = cost;
            second = i;
          }
        }
        i = i + 1;
      }
      if (second == 128) {
        creating = 0;
        root = first;
      } else {
        weights[used] = first_cost + second_cost;
        parent_node[first] = used;
        parent_node[second] = used;
        left_child[used] = first;
        right_child[used] = second;
        active[first] = 0;
        active[second] = 0;
        active[used] = 1;
        used = used + 1;
      }
    }
    int bit_count = 0;
    i = 0;
    while (i < 1024) {
      int symbol = symbols[i];
      int depth = 0;
      int node_id = symbol;
      while (node_id != root) {
        int parent = parent_node[node_id];
        int branch = 0;
        if (right_child[parent] == node_id) {
          branch = 1;
        }
        path_bits[depth] = branch;
        depth = depth + 1;
        node_id = parent;
      }
      bit_count = bit_count + depth;
      node_id = root;
      while (depth > 0) {
        depth = depth - 1;
        if (path_bits[depth] == 0) {
          node_id = left_child[node_id];
        } else {
          node_id = right_child[node_id];
        }
      }
      digest = mix(digest, node_id);
      i = i + 1;
    }
    digest = mix(digest, bit_count);
    segment = segment + 1;
  }
  return digest;
}
