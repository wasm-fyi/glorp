using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Dispatches milling jobs across a rotating tool magazine and accounts for wear dependent tool retirement.
    private static readonly int[] wear = new int[72];
    private static readonly int[] installed = new int[72];
    private static readonly int[] renewals = new int[12];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var batch = 0;
      while (batch < 34) {
        var tool = 0;
        while (tool < 72) {
          wear[tool] = 0;
          installed[tool] = 0;
          tool = tool + 1;
        }
        var band = 0;
        while (band < 12) {
          renewals[band] = 0;
          band = band + 1;
        }
        var operation = 0;
        var cursor = batch % 72;
        var service_time = 0;
        while (operation < 2550) {
          band = (29 * operation + 7 * (operation / 11) + 5 * batch) % 12;
          var depth = 2 + (31 * operation + 3 * batch) % 35;
          var distance = 0;
          var found = 0;
          while (distance < 72 && found == 0) {
            tool = (cursor + distance) % 72;
            if (tool % 12 == band) {
              if (wear[tool] + depth < 210) {
                wear[tool] = wear[tool] + depth;
                installed[tool] = installed[tool] + 1;
                cursor = tool;
                service_time = service_time + distance + depth;
                found = 1;
              } else {
                wear[tool] = 0;
                renewals[band] = renewals[band] + 1;
                service_time = service_time + 23 + distance;
              }
            }
            distance = distance + 1;
          }
          operation = operation + 1;
        }
        band = 0;
        while (band < 12) {
          digest = mix(digest, renewals[band]);
          band = band + 1;
        }
        tool = 0;
        while (tool < 72) {
          digest = mix(digest, installed[tool] + wear[tool]);
          tool = tool + 1;
        }
        digest = mix(digest, service_time);
        batch = batch + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
