using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Integrates moving exterior shadows across a greenhouse bay and resolves competing curtain levels.
    private static readonly int[] zone_light = new int[96];
    private static readonly int[] lighting_minutes = new int[96];
    private static readonly int[] curtain = new int[96];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var day = 0;
      while (day < 30) {
        var room = 0;
        while (room < 96) {
          lighting_minutes[room] = 0;
          curtain[room] = 0;
          room = room + 1;
        }
        var hour = 0;
        while (hour < 112) {
          room = 0;
          while (room < 96) {
            var shade = (room * 37 + 7 * (hour / 5) + day * 19) % 77;
            var solar = 48 + (hour * 31 + day * 11) % 137;
            if (shade < 28) {
              solar = solar * (23 + shade) / 63;
            }
            var desired = (room + 3 * day) % 37 + 101;
            if (solar > desired + 19 && curtain[room] < 4) {
              curtain[room] = curtain[room] + 1;
            } else if (solar < desired - 12 && curtain[room] > 0) {
              curtain[room] = curtain[room] - 1;
            }
            zone_light[room] = solar * (8 - curtain[room]) / 8;
            room = room + 1;
          }
          room = 0;
          while (room < 96) {
            var diffuse = (zone_light[room] * 6 + zone_light[(room + 95) % 96] + zone_light[(room + 1) % 96]) / 8;
            if (diffuse >= 96) {
              lighting_minutes[room] = lighting_minutes[room] + 5;
            }
            room = room + 1;
          }
          hour = hour + 1;
        }
        room = 0;
        while (room < 96) {
          digest = mix(digest, lighting_minutes[room] * 3 + curtain[room]);
          room = room + 1;
        }
        day = day + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
