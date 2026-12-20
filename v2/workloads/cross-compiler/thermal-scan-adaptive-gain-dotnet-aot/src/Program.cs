using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Calibrates thermal scanlines and routes masked hotspots through a separate gain curve before summing energy by sensor band.
    private static readonly int[] band_exposure = new int[16];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var frame = 0;
      while (frame < 32) {
        var band = 0;
        while (band < 16) {
          band_exposure[band] = 0;
          band = band + 1;
        }
        var sample = 0;
        while (sample < 16384) {
          var x = sample % 128;
          var y = sample / 128;
          var raw_peak = (73 * x + 47 * y + 17 * frame + x * y * 3) % 4096;
          var dark = 80 + (11 * x + 5 * frame) % 240;
          var gain = 4 + (x / 8 + frame) % 7;
          var corrected = raw_peak - dark;
          if (corrected < 0) {
            corrected = 0;
          }
          if ((29 * x + 17 * y + 7 * frame) % 119 < 21) {
            corrected = corrected / 4 + 704;
          } else {
            corrected = corrected * gain / 8;
          }
          if (corrected > 4095) {
            corrected = 4095;
          }
          band = x / 8;
          band_exposure[band] = band_exposure[band] + corrected;
          sample = sample + 1;
        }
        band = 0;
        while (band < 16) {
          digest = mix(digest, band_exposure[band]);
          band = band + 1;
        }
        frame = frame + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
