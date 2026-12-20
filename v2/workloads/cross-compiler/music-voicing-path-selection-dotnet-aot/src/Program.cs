using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Chooses playable four-part chord voicings with phrase anchors, hand-span limits, and smooth movement.
    private static readonly int[] candidate_low = new int[96];
    private static readonly int[] candidate_high = new int[96];
    private static readonly int[] previous_score = new int[96];
    private static readonly int[] next_score = new int[96];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var piece = 0;
      while (piece < 28) {
        var item = 0;
        while (item < 96) {
          candidate_low[item] = 0;
          candidate_high[item] = 0;
          previous_score[item] = 0;
          item = item + 1;
        }
        var beat = 0;
        while (beat < 384) {
          var root = (beat * 17 + beat / 5 * 3 + piece * 11) % 12;
          var quality = (beat / 7 + piece * 11) % 4;
          var phrase = beat % 16;
          item = 0;
          while (item < 96) {
            var low = 39 + root + (item * 7 + piece * 11) % 25;
            var high = low + 7 + (quality * 71 + item * 17) % 22;
            var score = 1000000;
            if (high - low <= 22 && high < 92) {
              var local_cost = (high / 3 + low / 5 + quality * 17) % 23;
              if (phrase == 15 && item % 4 != 0) {
                local_cost = local_cost + 47;
              }
              if (beat == 0) {
                score = local_cost;
              } else {
                var previous = 0;
                while (previous < 96) {
                  var lower_jump = low - candidate_low[previous];
                  var upper_jump = high - candidate_high[previous];
                  if (lower_jump < 0) {
                    lower_jump = 0 - lower_jump;
                  }
                  if (upper_jump < 0) {
                    upper_jump = 0 - upper_jump;
                  }
                  var step = previous_score[previous] + 3 * lower_jump + 5 * upper_jump + local_cost;
                  if (lower_jump + upper_jump < 21 && step < score) {
                    score = step;
                  }
                  previous = previous + 1;
                }
              }
            }
            next_score[item] = score;
            item = item + 1;
          }
          var best = 1000000;
          item = 0;
          while (item < 96) {
            candidate_low[item] = 39 + root + (item * 7 + piece * 11) % 25;
            candidate_high[item] = candidate_low[item] + 7 + (quality * 71 + item * 17) % 22;
            previous_score[item] = next_score[item];
            if (next_score[item] < best) {
              best = next_score[item];
            }
            item = item + 1;
          }
          digest = mix(digest, best);
          beat = beat + 1;
        }
        piece = piece + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
