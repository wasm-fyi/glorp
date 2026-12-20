import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Uses a bucketed planar index to answer density and nearest-distance queries for survey point clouds.
  private static final int[] buckets = new int[256];
  private static final int[] next_point = new int[2049];
  private static final int[] point_x = new int[2049];
  private static final int[] point_y = new int[2049];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int survey = 0;
    while (survey < 28) {
      int slot = 0;
      while (slot < 256) {
        buckets[slot] = 0;
        slot = slot + 1;
      }
      int entity_id = 1;
      while (entity_id <= 2048) {
        int x = (entity_id * 109 + (entity_id / 37) * survey * 43 + survey * 71) % 1024;
        int y = (entity_id * 157 + (entity_id / 19) * 31 + survey * 37) % 1024;
        slot = (y / 64) * 16 + x / 64;
        point_x[entity_id] = x;
        point_y[entity_id] = y;
        next_point[entity_id] = buckets[slot];
        buckets[slot] = entity_id;
        entity_id = entity_id + 1;
      }
      int request = 0;
      while (request < 160) {
        int x = (request * 71 + (request / 11) * survey * 37 + survey * 17) % 1024;
        int y = (request * 193 + (request / 17) * 47 + survey * 53) % 1024;
        int radius = 14 + (request * 13 + survey * 17) % 119;
        int cutoff = radius * radius;
        int closest = cutoff + 1;
        int count = 0;
        int low_y = 0;
        int high_y = 15;
        int low_x = 0;
        int high_x = 15;
        if (x >= radius) {
          low_x = (x - radius) / 64;
        }
        if (y >= radius) {
          low_y = (y - radius) / 64;
        }
        if (x + radius < 1024) {
          high_x = (x + radius) / 64;
        }
        if (y + radius < 1024) {
          high_y = (y + radius) / 64;
        }
        int box_y = low_y;
        while (box_y <= high_y) {
          int box_x = low_x;
          while (box_x <= high_x) {
            entity_id = buckets[16 * box_y + box_x];
            while (entity_id > 0) {
              int dx = x - point_x[entity_id];
              int dy = y - point_y[entity_id];
              int distance = dx * dx + dy * dy;
              if (distance <= cutoff) {
                count = count + 1;
                if (distance < closest) {
                  closest = distance;
                }
              }
              entity_id = next_point[entity_id];
            }
            box_x = box_x + 1;
          }
          box_y = box_y + 1;
        }
        digest = mix(digest, count);
        digest = mix(digest, closest);
        request = request + 1;
      }
      survey = survey + 1;
    }
    return digest;
  }
}
