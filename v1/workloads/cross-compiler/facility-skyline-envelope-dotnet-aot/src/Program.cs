using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Extracts an industrial floor obstruction skyline using linked interval events and a bounded height multiset.
    private static readonly int[] head_at = new int[513];
    private static readonly int[] next_event = new int[1537];
    private static readonly int[] height_of = new int[1537];
    private static readonly int[] population = new int[257];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var facility = 0;
      while (facility < 30) {
        var x = 0;
        while (x <= 512) {
          head_at[x] = 0;
          x = x + 1;
        }
        var elevation = 0;
        while (elevation <= 256) {
          population[elevation] = 0;
          elevation = elevation + 1;
        }
        var item = 0;
        while (item < 768) {
          var left = (item * 131 + (item / 29) * 17 + facility * 67) % 512;
          var right = left + 2 + (item * 17 + facility * 23) % 57;
          if (right > 512) {
            right = 512;
          }
          elevation = 1 + (item * 31 + (item / 17) * 7 + facility * 43) % 256;
          var open_edge = item * 2 + 1;
          var close_edge = open_edge + 1;
          next_event[open_edge] = head_at[left];
          height_of[open_edge] = elevation;
          head_at[left] = open_edge;
          next_event[close_edge] = head_at[right];
          height_of[close_edge] = elevation;
          head_at[right] = close_edge;
          item = item + 1;
        }
        x = 0;
        var peak = 0;
        var previous = 0;
        var filled_area = 0;
        while (x <= 512) {
          var event_id = head_at[x];
          while (event_id > 0) {
            elevation = height_of[event_id];
            if (event_id % 2 == 1) {
              population[elevation] = population[elevation] + 1;
              if (elevation > peak) {
                peak = elevation;
              }
            } else {
              population[elevation] = population[elevation] - 1;
            }
            event_id = next_event[event_id];
          }
          while (peak > 0 && population[peak] == 0) {
            peak = peak - 1;
          }
          if (peak != previous) {
            digest = mix(digest, x);
            digest = mix(digest, peak);
            previous = peak;
          }
          filled_area = filled_area + peak;
          x = x + 1;
        }
        digest = mix(digest, filled_area);
        facility = facility + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
