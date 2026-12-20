module main;
extern fn void reset_buffer(void* destination, usz length);

int[131072] children;
int[8192] counts;
int[15] letters;

// Fold benchmark outputs in the same order as the independent model.
fn int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}
// Builds a counted radix trie for inventory label collation and answers observed-prefix queries.
fn int benchmark() @export("benchmark") {
  int digest = 17;
  int depot = 0;
  while (depot < 12) {
    reset_buffer(&children, 524288);
    int pos = 131072;
    int item = 0;
    int next_node = 1;
    while (item < 512) {
      int length = 5 + (item * 17 + depot) % 8;
      pos = 0;
      while (pos < length) {
        int symbol = ((item / 11) * (pos + 7) * 13 + item * (19 + pos) + depot * 5) % 16;
        if (pos < 3) {
          symbol = ((item / 19) * (pos + 7) + depot * 3) % 16;
        }
        letters[pos] = symbol;
        pos = pos + 1;
      }
      int node_id = 0;
      pos = 0;
      while (pos < length) {
        int edge = node_id * 16 + letters[pos];
        int child = children[edge];
        if (child == 0) {
          child = next_node;
          next_node = next_node + 1;
          children[edge] = child;
          counts[child] = 0;
        }
        counts[child] = counts[child] + 1;
        node_id = child;
        pos = pos + 1;
      }
      node_id = 0;
      pos = 0;
      while (pos < length - 2) {
        node_id = children[node_id * 16 + letters[pos]];
        digest = mix(digest, counts[node_id]);
        pos = pos + 1;
      }
      item = item + 1;
    }
    digest = mix(digest, next_node);
    depot = depot + 1;
  }
  return digest;
}
