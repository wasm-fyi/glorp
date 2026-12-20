using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Decodes multiplexed instrument channels and ranks dominant Walsh coefficients over synchronized sample blocks.
    private static readonly int[] sample_block = new int[256];
    private static readonly int[] power = new int[256];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var instrument = 0;
      while (instrument < 32) {
        var bin = 0;
        while (bin < 256) {
          power[bin] = 0;
          bin = bin + 1;
        }
        var frame = 0;
        while (frame < 24) {
          var sample = 0;
          while (sample < 256) {
            var carriers = 0;
            var lane = 1;
            while (lane <= 8) {
              var speaker = (instrument * 37 + frame * 11 + lane * 53) % 256;
              var code_sign = 1;
              var address = sample;
              while (address > 0 && speaker > 0) {
                if (address % 2 == 1 && speaker % 2 == 1) {
                  code_sign = 0 - code_sign;
                }
                address = address / 2;
                speaker = speaker / 2;
              }
              carriers = carriers + code_sign * (13 + lane * lane + frame % 7);
              lane = lane + 1;
            }
            sample_block[sample] = carriers + (sample * 31 + instrument * 13 + frame * 17) % 61 - 30;
            sample = sample + 1;
          }
          var stride = 1;
          while (stride < 256) {
            var group = 0;
            while (group < 256) {
              var item = 0;
              while (item < stride) {
                var left = group + item;
                var right = left + stride;
                var a = sample_block[left];
                var b = sample_block[right];
                sample_block[left] = a + b;
                sample_block[right] = a - b;
                item = item + 1;
              }
              group = group + stride * 2;
            }
            stride = stride * 2;
          }
          bin = 0;
          while (bin < 256) {
            var coefficient = sample_block[bin];
            if (coefficient < 0) {
              coefficient = 0 - coefficient;
            }
            power[bin] = power[bin] + coefficient;
            bin = bin + 1;
          }
          frame = frame + 1;
        }
        var place = 0;
        while (place < 12) {
          var best = 0;
          bin = 1;
          while (bin < 256) {
            if (power[bin] > power[best]) {
              best = bin;
            }
            bin = bin + 1;
          }
          digest = mix(digest, best);
          digest = mix(digest, power[best]);
          power[best] = 0;
          place = place + 1;
        }
        instrument = instrument + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
