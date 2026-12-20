using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Stable radix ordering and parcel weight reconciliation across 24 distribution centers.
    private static readonly int[] parcel_keys = new int[2048];
    private static readonly int[] parcel_weights = new int[2048];
    private static readonly int[] sorted_keys = new int[2048];
    private static readonly int[] sorted_weights = new int[2048];
    private static readonly int[] buckets = new int[32];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var depot = 0;
      while (depot < 24) {
        var i = 0;
        while (i < 2048) {
          var destination = (i * i + depot * 13 + (i / 19) * 17) % 113;
          var service = (i * 13 + depot * 7 + i / 37) % 6;
          parcel_keys[i] = 128 * service + destination;
          parcel_weights[i] = (i * 31 + (i / 13) * 17 + depot * 13) % 983 + 17;
          i = i + 1;
        }
        var radix = 1;
        while (radix <= 32) {
          var bucket = 0;
          while (bucket < 32) {
            buckets[bucket] = 0;
            bucket = bucket + 1;
          }
          i = 0;
          while (i < 2048) {
            var pass_key = parcel_keys[i];
            bucket = (pass_key / radix) % 32;
            buckets[bucket] = buckets[bucket] + 1;
            i = i + 1;
          }
          bucket = 0;
          var offset = 0;
          while (bucket < 32) {
            var count = buckets[bucket];
            buckets[bucket] = offset;
            offset = offset + count;
            bucket = bucket + 1;
          }
          i = 0;
          while (i < 2048) {
            var pass_key_2 = parcel_keys[i];
            bucket = (pass_key_2 / radix) % 32;
            offset = buckets[bucket];
            sorted_keys[offset] = parcel_keys[i];
            sorted_weights[offset] = parcel_weights[i];
            buckets[bucket] = offset + 1;
            i = i + 1;
          }
          i = 0;
          while (i < 2048) {
            parcel_keys[i] = sorted_keys[i];
            parcel_weights[i] = sorted_weights[i];
            i = i + 1;
          }
          radix = radix * 32;
        }
        var weight = 0;
        var prev = parcel_keys[0];
        i = 0;
        while (i < 2048) {
          var key = parcel_keys[i];
          if (key != prev) {
            digest = mix(digest, prev);
            digest = mix(digest, weight);
            weight = 0;
            prev = key;
          }
          weight = weight + parcel_weights[i];
          digest = mix(digest, parcel_weights[i]);
          i = i + 1;
        }
        digest = mix(digest, prev);
        digest = mix(digest, weight);
        depot = depot + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
