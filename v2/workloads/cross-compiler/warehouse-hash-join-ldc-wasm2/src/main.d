module workload;

// Fold benchmark outputs in the same order as the independent model.
private int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}

// Build-side chaining and grouped fact/dimension aggregation with duplicate keys.
private int[1024] heads;
private int[3072] links;
private int[3072] sku;
private int[3072] price;
private int[96] totals;
private int[96] counts;
pragma(inline, false) private void resetWorkingSet() {
    totals[] = 0;
    counts[] = 0;
}

extern(C) int benchmark() {
  int digest = 17;
  int week = 0;
  while (week < 18) {
    int i = 0;
    while (i < 1024) {
      heads[i] = -1;
      i = i + 1;
    }
    resetWorkingSet();
    i = 96;
    i = 0;
    while (i < 3072) {
      int key = (i * 853 + (i / 9) * 149 + week * 67) % 2707;
      int slot = (key * 677) % 1024;
      sku[i] = key;
      price[i] = (i * 557 + week * 17) % 1909 + 1;
      links[i] = heads[slot];
      heads[slot] = i;
      i = i + 1;
    }
    i = 0;
    while (i < 8192) {
      int key = (i * 619 + (i / 21) * 411 + week * 107) % 3019;
      int quantity = ((i * 17) % 23) + 1;
      int record = heads[(key * 677) % 1024];
      int region = (i / 63) % 12;
      while (record >= 0) {
        if (sku[record] == key) {
          int group = region * 8 + (record * 11 + week) % 8;
          totals[group] = totals[group] + price[record] * quantity;
          counts[group] = counts[group] + 1;
        }
        record = links[record];
      }
      i = i + 1;
    }
    i = 0;
    while (i < 96) {
      digest = mix(digest, totals[i]);
      digest = mix(digest, counts[i]);
      i = i + 1;
    }
    week = week + 1;
  }
  return digest;
}
