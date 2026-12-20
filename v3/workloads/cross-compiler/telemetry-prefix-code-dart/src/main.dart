// Fold benchmark outputs in the same order as the independent model.
int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}

// Builds a deterministic Huffman tree for telemetry symbols and traverses its emitted prefix codes.
final weights = List<int>.filled(128, 0);
final parent_node = List<int>.filled(128, 0);
final left_child = List<int>.filled(128, 0);
final right_child = List<int>.filled(128, 0);
final active = List<int>.filled(128, 0);
final path_bits = List<int>.filled(64, 0);
final symbols = List<int>.filled(1024, 0);

int benchmark() {
  var digest = 17;
  var segment = 0;
  while (segment < 30) {
    var i = 0;
    while (i < 128) {
      active[i] = 0;
      weights[i] = 0;
      parent_node[i] = 0;
      i = i + 1;
    }
    i = 0;
    while (i < 1024) {
      var symbol = (i * 71 + segment * 17 + (i ~/ 19) * 13) % 64;
      if (i % 7 < 4) {
        symbol = (i * 3 + segment * 11 + (i ~/ 13) * 17) % 19;
      }
      symbols[i] = symbol;
      weights[symbol] = weights[symbol] + 1;
      active[symbol] = 1;
      i = i + 1;
    }
    var used = 64;
    var creating = 1;
    var root = 0;
    while (creating > 0) {
      var first = 128;
      var second = 128;
      var first_cost = 2048;
      var second_cost = 2048;
      i = 0;
      while (i < used) {
        if (active[i] == 1) {
          var cost = weights[i];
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
    var bit_count = 0;
    i = 0;
    while (i < 1024) {
      var symbol = symbols[i];
      var depth = 0;
      var node_id = symbol;
      while (node_id != root) {
        var parent = parent_node[node_id];
        var branch = 0;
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
void main() { print(benchmark()); }
