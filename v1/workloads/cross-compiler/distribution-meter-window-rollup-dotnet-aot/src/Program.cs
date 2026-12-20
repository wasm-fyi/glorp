using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Reduces metered charging sessions into district tariff ledgers and reports interval deltas.
    private static readonly int[] district_energy = new int[72];
    private static readonly int[] district_revenue = new int[72];
    private static readonly int[] service_class = new int[72];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var billing_day = 0;
      while (billing_day < 24) {
        var district = 0;
        while (district < 72) {
          district_energy[district] = 0;
          district_revenue[district] = 0;
          service_class[district] = 0;
          district = district + 1;
        }
        var session = 0;
        while (session < 4096) {
          district = (session * 97 + (session / 19) * 43 + billing_day * 31) % 72;
          var delivered = 40 + (session * 97 + (session / 7) * 137 + billing_day * 41) % 931;
          var hour = (session * 19 + billing_day * 17) % 24;
          var tariff = 17 + district % 9;
          if (hour >= 16 && hour < 21) {
            tariff = tariff + 11;
          }
          if ((session + billing_day * 7) % 37 == 0) {
            district_revenue[district] = district_revenue[district] - delivered * tariff;
            district_energy[district] = district_energy[district] - delivered;
          } else {
            district_revenue[district] = district_revenue[district] + delivered * tariff;
            district_energy[district] = district_energy[district] + delivered;
            service_class[district] = service_class[district] + 1;
          }
          session = session + 1;
        }
        district = 0;
        while (district < 72) {
          digest = mix(digest, district_energy[district] + 1000000);
          digest = mix(digest, district_revenue[district] + 3000000);
          digest = mix(digest, service_class[district]);
          district = district + 1;
        }
        billing_day = billing_day + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
