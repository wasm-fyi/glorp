using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Builds an item co-occurrence index for basket data and selects top related items for each stocked product.
    private static readonly int[] cooccurrence = new int[16384];
    private static readonly int[] basket = new int[12];
    private static readonly int[] priority = new int[128];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var period = 0;
      while (period < 22) {
        var pos = 0;
        while (pos < 16384) {
          cooccurrence[pos] = 0;
          pos = pos + 1;
        }
        var transaction = 0;
        while (transaction < 640) {
          var count = 4 + (transaction * 19 + period * 31) % 9;
          var item = 0;
          while (item < count) {
            var family = (transaction * 71 + (transaction / 17) * 13 + period * 41) % 16;
            basket[item] = family * 8 + (transaction * (7 + item) + (item / 3) * 13 + period * 19) % 8;
            if (item % 4 == 0) {
              basket[item] = (transaction * 97 + item * 71 + period * 19) % 128;
            }
            item = item + 1;
          }
          item = 0;
          while (item < count) {
            var first = basket[item];
            var next = item + 1;
            while (next < count) {
              var second = basket[next];
              if (first != second) {
                pos = first * 128 + second;
                cooccurrence[pos] = cooccurrence[pos] + 1;
                pos = second * 128 + first;
                cooccurrence[pos] = cooccurrence[pos] + 1;
              }
              next = next + 1;
            }
            item = item + 1;
          }
          transaction = transaction + 1;
        }
        var sku = 0;
        while (sku < 128) {
          var other = 0;
          while (other < 128) {
            priority[other] = cooccurrence[sku * 128 + other];
            other = other + 1;
          }
          var index = 0;
          while (index < 6) {
            var selected = 0;
            other = 1;
            while (other < 128) {
              if (priority[other] > priority[selected]) {
                selected = other;
              }
              other = other + 1;
            }
            digest = mix(digest, selected);
            digest = mix(digest, priority[selected]);
            priority[selected] = -1;
            index = index + 1;
          }
          sku = sku + 1;
        }
        period = period + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
