// Fold benchmark outputs in the same order as the independent model.
static int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}

// Builds compressed adjacency for eight site crawls and computes fixed-point link rank.
static int offsets[769];
static int links[6912];
static int rank_scores[768];
static int next_scores[768];
__attribute__((noinline)) static void reset_working_set(void) {
    __builtin_memset(next_scores, 0, sizeof(next_scores));
}

int benchmark(void) {
  int digest = 17;
  int crawl = 0;
  while (crawl < 8) {
    int page = 0;
    int used = 0;
    while (page < 768) {
      offsets[page] = used;
      int degree = (page * 7 + page / 11 + crawl * 3) % 10;
      int j = 0;
      while (j < degree) {
        int neighbor = (page * 13 + j * j * 31 + j * (crawl + 47) + crawl * 11) % 768;
        if (j < 3) {
          neighbor = (page / 24) * 24 + (page * 7 + j * 5 + crawl) % 24;
        }
        links[used] = neighbor;
        used = used + 1;
        j = j + 1;
      }
      rank_scores[page] = 10000;
      page = page + 1;
    }
    offsets[768] = used;
    int round = 0;
    while (round < 36) {
      int dangling = 0;
      reset_working_set();
      page = 768;
      page = 0;
      while (page < 768) {
        int j = offsets[page];
        int edge_end = offsets[page + 1];
        if (j == edge_end) {
          dangling = dangling + rank_scores[page];
        } else {
          int current_rank = rank_scores[page];
          int share = current_rank / (edge_end - j);
          while (j < edge_end) {
            int neighbor = links[j];
            next_scores[neighbor] = next_scores[neighbor] + share;
            j = j + 1;
          }
        }
        page = page + 1;
      }
      page = 0;
      while (page < 768) {
        rank_scores[page] = 1300 + (next_scores[page] + dangling / 768) * 87 / 100;
        page = page + 1;
      }
      digest = mix(digest, dangling);
      round = round + 1;
    }
    page = 0;
    while (page < 768) {
      digest = mix(digest, rank_scores[page]);
      page = page + 1;
    }
    crawl = crawl + 1;
  }
  return digest;
}
