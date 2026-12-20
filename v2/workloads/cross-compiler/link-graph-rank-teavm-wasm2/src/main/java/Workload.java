import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Builds compressed adjacency for eight site crawls and computes fixed-point link rank.
  private static final int[] offsets = new int[769];
  private static final int[] links = new int[6912];
  private static final int[] rank_scores = new int[768];
  private static final int[] next_scores = new int[768];
  @Export(name = "benchmark")
  public static int benchmark() {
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
        page = 0;
        while (page < 768) {
          next_scores[page] = 0;
          page = page + 1;
        }
        page = 0;
        while (page < 768) {
          int j = offsets[page];
          int edge_end = offsets[page + 1];
          if (j == edge_end) {
            dangling = dangling + rank_scores[page];
          } else {
            int share = rank_scores[page] / (edge_end - j);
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
}
