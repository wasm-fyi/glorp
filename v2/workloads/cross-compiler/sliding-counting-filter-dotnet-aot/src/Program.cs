using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Tracks duplicate sensor sessions with three counting-filter projections and an exact active-window audit.
    private static readonly int[] recent = new int[384];
    private static readonly int[] exact = new int[4096];
    private static readonly int[] hashed = new int[1024];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var site = 0;
      while (site < 30) {
        var pos = 0;
        while (pos < 1024) {
          hashed[pos] = 0;
          pos = pos + 1;
        }
        pos = 0;
        while (pos < 4096) {
          exact[pos] = 0;
          pos = pos + 1;
        }
        var packet = 0;
        var predicted = 0;
        var duplicate = 0;
        var false_positive = 0;
        while (packet < 8192) {
          var slot = packet % 384;
          if (packet >= 384) {
            var previous_id = recent[slot];
            var a = (previous_id * 73 + (previous_id / 13) * 31 + site * 29) % 1024;
            var b = (previous_id * 19 + (previous_id / 31) * 47 + site * 17) % 1024;
            var c = (previous_id * 47 + (previous_id / 11) * 73 + site * 13) % 1024;
            hashed[a] = hashed[a] - 1;
            hashed[b] = hashed[b] - 1;
            hashed[c] = hashed[c] - 1;
            exact[previous_id] = exact[previous_id] - 1;
          }
          var device_id = (packet * 193 + (packet / 17) * 71 + site * 83) % 4096;
          if ((packet * 71 + site * 29) % 83 < 34) {
            device_id = (packet * 53 + (packet / 23) * 71 + site * 17) % 384;
          }
          var a_2 = (device_id * 73 + (device_id / 13) * 31 + site * 29) % 1024;
          var b_2 = (device_id * 19 + (device_id / 31) * 47 + site * 17) % 1024;
          var c_2 = (device_id * 47 + (device_id / 11) * 73 + site * 13) % 1024;
          if (hashed[a_2] > 0 && hashed[b_2] > 0 && hashed[c_2] > 0) {
            predicted = predicted + 1;
            if (exact[device_id] == 0) {
              false_positive = false_positive + 1;
            }
          }
          if (exact[device_id] > 0) {
            duplicate = duplicate + 1;
          }
          hashed[a_2] = hashed[a_2] + 1;
          hashed[b_2] = hashed[b_2] + 1;
          hashed[c_2] = hashed[c_2] + 1;
          exact[device_id] = exact[device_id] + 1;
          recent[slot] = device_id;
          if (packet % 67 == 0) {
            digest = mix(digest, predicted);
            digest = mix(digest, duplicate);
            digest = mix(digest, false_positive);
          }
          packet = packet + 1;
        }
        digest = mix(digest, predicted);
        digest = mix(digest, duplicate);
        digest = mix(digest, false_positive);
        site = site + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
