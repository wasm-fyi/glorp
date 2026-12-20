using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Accumulates optical exposure and saturation counts over masked tiles from a bank of inspection sensors.
    private static readonly int[] luminance = new int[20480];
    private static readonly int[] usable = new int[20480];
    private static readonly int[] tile_exposure = new int[80];
    private static readonly int[] tile_saturation = new int[80];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var frame = 0;
      while (frame < 18) {
        var i = 0;
        while (i < 20480) {
          var x = i % 160;
          var y = i / 160;
          luminance[i] = (x * 31 + y * 19 + x * y * 13 + (x / 17) * frame * 47) % 1024;
          var mask_value = 1;
          if ((x * 11 + y * 17 + frame * 31) % 73 < 7) {
            mask_value = 0;
          }
          usable[i] = mask_value;
          i = i + 1;
        }
        i = 0;
        while (i < 80) {
          tile_exposure[i] = 0;
          tile_saturation[i] = 0;
          i = i + 1;
        }
        i = 0;
        while (i < 20480) {
          var x_2 = i % 160;
          var y_2 = i / 160;
          var tile = (x_2 / 16) + 10 * (y_2 / 16);
          var reading = luminance[i];
          tile_exposure[tile] = tile_exposure[tile] + reading * usable[i];
          if (reading >= 984 && usable[i] > 0) {
            tile_saturation[tile] = tile_saturation[tile] + 1;
          }
          i = i + 1;
        }
        i = 0;
        while (i < 80) {
          digest = mix(digest, tile_exposure[i]);
          digest = mix(digest, tile_saturation[i]);
          i = i + 1;
        }
        frame = frame + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
