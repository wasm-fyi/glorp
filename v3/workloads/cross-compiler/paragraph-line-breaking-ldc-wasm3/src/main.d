module workload;

// Fold benchmark outputs in the same order as the independent model.
private int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}

// Lays out variable-width paragraphs using cubic raggedness, break penalties and line reconstruction.
private int[384] word_width;
private int[384] break_fee;
private int[385] plan_cost;
private int[384] line_stop;
extern(C) int benchmark() {
  int digest = 17;
  int document = 0;
  while (document < 40) {
    int words = 300 + (document * 47) % 85;
    int margin = 92 + document % 41;
    int pos = 0;
    while (pos < words) {
      word_width[pos] = 2 + (pos * 13 + document * 7 + (pos / 11) * 19) % 19;
      break_fee[pos] = (pos * 19 + document * 17) % 79;
      pos = pos + 1;
    }
    plan_cost[words] = 0;
    pos = words;
    while (pos > 0) {
      pos = pos - 1;
      int width = 0;
      int best = 100000000;
      int best_end = pos + 1;
      int next_pos = pos;
      while (next_pos < words && width <= margin) {
        width = width + word_width[next_pos];
        if (width <= margin) {
          int remaining = margin - width;
          int fee = plan_cost[next_pos + 1];
          if (next_pos + 1 < words) {
            fee = fee + remaining * remaining * remaining + break_fee[next_pos];
          }
          if (fee < best) {
            best = fee;
            best_end = next_pos + 1;
          }
        }
        width = width + 2;
        next_pos = next_pos + 1;
      }
      plan_cost[pos] = best;
      line_stop[pos] = best_end;
    }
    digest = mix(digest, plan_cost[0]);
    pos = 0;
    while (pos < words) {
      int next_pos = line_stop[pos];
      digest = mix(digest, next_pos - pos);
      pos = next_pos;
    }
    document = document + 1;
  }
  return digest;
}
