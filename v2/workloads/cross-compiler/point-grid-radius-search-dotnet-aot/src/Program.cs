using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Uses a bucketed planar index to answer density and nearest-distance queries for survey point clouds.
    private static readonly int[] buckets = new int[256];
    private static readonly int[] next_point = new int[2049];
    private static readonly int[] point_x = new int[2049];
    private static readonly int[] point_y = new int[2049];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var survey = 0;
      while (survey < 28) {
        var slot = 0;
        while (slot < 256) {
          buckets[slot] = 0;
          slot = slot + 1;
        }
        var entity_id = 1;
        while (entity_id <= 2048) {
          var x = (entity_id * 109 + (entity_id / 37) * survey * 43 + survey * 71) % 1024;
          var y = (entity_id * 157 + (entity_id / 19) * 31 + survey * 37) % 1024;
          slot = (y / 64) * 16 + x / 64;
          point_x[entity_id] = x;
          point_y[entity_id] = y;
          next_point[entity_id] = buckets[slot];
          buckets[slot] = entity_id;
          entity_id = entity_id + 1;
        }
        var request = 0;
        while (request < 160) {
          var x_2 = (request * 71 + (request / 11) * survey * 37 + survey * 17) % 1024;
          var y_2 = (request * 193 + (request / 17) * 47 + survey * 53) % 1024;
          var radius = 14 + (request * 13 + survey * 17) % 119;
          var cutoff = radius * radius;
          var closest = cutoff + 1;
          var count = 0;
          var low_y = 0;
          var high_y = 15;
          var low_x = 0;
          var high_x = 15;
          if (x_2 >= radius) {
            low_x = (x_2 - radius) / 64;
          }
          if (y_2 >= radius) {
            low_y = (y_2 - radius) / 64;
          }
          if (x_2 + radius < 1024) {
            high_x = (x_2 + radius) / 64;
          }
          if (y_2 + radius < 1024) {
            high_y = (y_2 + radius) / 64;
          }
          var box_y = low_y;
          while (box_y <= high_y) {
            var box_x = low_x;
            while (box_x <= high_x) {
              entity_id = buckets[16 * box_y + box_x];
              while (entity_id > 0) {
                var dx = x_2 - point_x[entity_id];
                var dy = y_2 - point_y[entity_id];
                var distance = dx * dx + dy * dy;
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

    public static int Main() => Reconcile();
}
