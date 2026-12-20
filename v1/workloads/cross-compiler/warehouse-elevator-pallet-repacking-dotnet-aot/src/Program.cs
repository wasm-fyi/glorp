using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Reconciles pallet mass against bay axle limits and moves overflow stock through a neighboring consolidation lane.
    private static readonly int[] mass = new int[90];
    private static readonly int[] overflow = new int[90];
    private static readonly int[] transferred = new int[90];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var run_id = 0;
      while (run_id < 36) {
        var bay = 0;
        while (bay < 90) {
          mass[bay] = 0;
          overflow[bay] = 0;
          transferred[bay] = 0;
          bay = bay + 1;
        }
        var load_id = 0;
        while (load_id < 3810) {
          bay = (13 * load_id + 19 * (load_id / 7) + 23 * run_id) % 90;
          var pieces = 24 + (5 * load_id + 11 * run_id) % 263;
          var left = pieces;
          var routes = 0;
          while (left > 0 && routes < 4) {
            var headroom = 1078 + (61 * bay + 19 * run_id) % 642 - mass[bay];
            var moved = left;
            if (headroom < moved) {
              moved = headroom;
            }
            mass[bay] = mass[bay] + moved;
            transferred[bay] = transferred[bay] + routes * moved;
            left = left - moved;
            bay = (bay + 11) % 90;
            routes = routes + 1;
          }
          overflow[bay] = overflow[bay] + left;
          if (load_id % 7 == 6) {
            var served_bay = (37 * load_id + run_id) % 90;
            mass[served_bay] = mass[served_bay] / 4;
          }
          load_id = load_id + 1;
        }
        bay = 0;
        while (bay < 90) {
          digest = mix(digest, mass[bay] + 5 * overflow[bay] + transferred[bay]);
          bay = bay + 1;
        }
        run_id = run_id + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
