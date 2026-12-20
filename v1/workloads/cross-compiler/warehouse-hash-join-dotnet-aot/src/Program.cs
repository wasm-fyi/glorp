using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Build-side chaining and grouped fact/dimension aggregation with duplicate keys.
    private static readonly int[] heads = new int[1024];
    private static readonly int[] links = new int[3072];
    private static readonly int[] sku = new int[3072];
    private static readonly int[] price = new int[3072];
    private static readonly int[] totals = new int[96];
    private static readonly int[] counts = new int[96];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var week = 0;
      while (week < 18) {
        var i = 0;
        while (i < 1024) {
          heads[i] = -1;
          i = i + 1;
        }
        i = 0;
        while (i < 96) {
          totals[i] = 0;
          counts[i] = 0;
          i = i + 1;
        }
        i = 0;
        while (i < 3072) {
          var key = (i * 853 + (i / 9) * 149 + week * 67) % 2707;
          var slot = (key * 677) % 1024;
          sku[i] = key;
          price[i] = (i * 557 + week * 17) % 1909 + 1;
          links[i] = heads[slot];
          heads[slot] = i;
          i = i + 1;
        }
        i = 0;
        while (i < 8192) {
          var key = (i * 619 + (i / 21) * 411 + week * 107) % 3019;
          var quantity = ((i * 17) % 23) + 1;
          var record = heads[(key * 677) % 1024];
          var region = (i / 63) % 12;
          while (record >= 0) {
            if (sku[record] == key) {
              var group = region * 8 + (record * 11 + week) % 8;
              totals[group] = totals[group] + price[record] * quantity;
              counts[group] = counts[group] + 1;
            }
            record = links[record];
          }
          i = i + 1;
        }
        i = 0;
        while (i < 96) {
          digest = mix(digest, totals[i]);
          digest = mix(digest, counts[i]);
          i = i + 1;
        }
        week = week + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
