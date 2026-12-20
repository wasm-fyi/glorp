module workload;
extern(C) void glorp_bulk_fill(void* dst, int value, size_t len);
extern(C) void glorp_bulk_copy(void* dst, const(void)* source, size_t len);

// Fold benchmark outputs in the same order as the independent model.
private int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}

// Resolves render-pass prerequisites into execution order and computes the resource graph critical path.
private int[3072] consumers;
private int[3072] edge_next;
private int[1024] head_out;
private int[1024] indegree;
private int[1024] earliest;
private int[1024] durations;
private int[1024] pending;
extern(C) int benchmark() {
  int digest = 17;
  int scene = 0;
  while (scene < 32) {
    glorp_bulk_fill(&head_out[0], 0, cast(size_t)(1024 * 4));
    glorp_bulk_fill(&indegree[0], 0, cast(size_t)(1024 * 4));
    glorp_bulk_fill(&earliest[0], 0, cast(size_t)(1024 * 4));
    int pass_id = 0;
    while (pass_id < 1024) {
      durations[pass_id] = 1 + (pass_id * 19 + (pass_id / 17) * 31 + scene * 13) % 57;
      pass_id = pass_id + 1;
    }
    int edge = 0;
    pass_id = 1;
    while (pass_id < 1024) {
      int count = 1 + (pass_id * 31 + scene * 11) % 3;
      int j = 0;
      while (j < count) {
        int producer = (pass_id * (19 + j) + scene * (13 + j * 19) + (pass_id / 31) * 11) % pass_id;
        consumers[edge] = pass_id;
        edge_next[edge] = head_out[producer];
        head_out[producer] = edge + 1;
        indegree[pass_id] = indegree[pass_id] + 1;
        edge = edge + 1;
        j = j + 1;
      }
      pass_id = pass_id + 1;
    }
    int read_index = 0;
    int write_index = 1;
    pending[0] = 0;
    while (read_index < write_index) {
      pass_id = pending[read_index];
      edge = head_out[pass_id];
      int finish = earliest[pass_id] + durations[pass_id];
      while (edge > 0) {
        int consumer = consumers[edge - 1];
        if (finish > earliest[consumer]) {
          earliest[consumer] = finish;
        }
        indegree[consumer] = indegree[consumer] - 1;
        if (indegree[consumer] == 0) {
          pending[write_index] = consumer;
          write_index = write_index + 1;
        }
        edge = edge_next[edge - 1];
      }
      read_index = read_index + 1;
    }
    pass_id = 0;
    while (pass_id < 1024) {
      digest = mix(digest, earliest[pass_id]);
      pass_id = pass_id + 1;
    }
    digest = mix(digest, write_index);
    scene = scene + 1;
  }
  return digest;
}
