using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Packs sprite rectangles into texture pages by skyline search with rotation and contact-based tie-breaking.
    private static readonly int[] columns = new int[384];
    private static readonly int[] bounds = new int[4];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var atlas = 0;
      while (atlas < 12) {
        var x = 0;
        while (x < 384) {
          columns[x] = 0;
          x = x + 1;
        }
        var page = 0;
        while (page < 4) {
          bounds[page] = 0;
          page = page + 1;
        }
        var sprite = 0;
        while (sprite < 120) {
          var natural_w = 5 + (sprite * 71 + (sprite / 9) * 19 + atlas * 31) % 29;
          var natural_h = 4 + (sprite * 31 + (sprite / 11) * 47 + atlas * 17) % 31;
          var winner_page = 4;
          var winner_x = 0;
          var winner_y = 0;
          var winner_w = 0;
          var winner_h = 0;
          var best = 999999;
          var contact = 999999;
          page = 0;
          while (page < 4) {
            var rotate = 0;
            while (rotate < 2) {
              var width = natural_w;
              var height = natural_h;
              if (rotate == 1) {
                width = natural_h;
                height = natural_w;
              }
              x = 0;
              while (x + width <= 96) {
                var fixture_base = page * 96 + x;
                var y = 0;
                var sum = 0;
                var col = 0;
                while (col < width) {
                  var level = columns[fixture_base + col];
                  if (level > y) {
                    y = level;
                  }
                  sum = sum + level;
                  col = col + 1;
                }
                var top = y + height;
                var gap = width * y - sum;
                if (top <= 384 && (top < best || (top == best && gap < contact))) {
                  best = top;
                  contact = gap;
                  winner_page = page;
                  winner_x = x;
                  winner_y = y;
                  winner_w = width;
                  winner_h = height;
                }
                x = x + 4;
              }
              rotate = rotate + 1;
            }
            page = page + 1;
          }
          digest = mix(digest, winner_page);
          if (winner_page < 4) {
            digest = mix(digest, winner_x);
            digest = mix(digest, winner_y);
            digest = mix(digest, winner_w * 64 + winner_h);
            var col_2 = 0;
            while (col_2 < winner_w) {
              columns[winner_page * 96 + winner_x + col_2] = best;
              col_2 = col_2 + 1;
            }
            if (best > bounds[winner_page]) {
              bounds[winner_page] = best;
            }
          }
          sprite = sprite + 1;
        }
        page = 0;
        while (page < 4) {
          digest = mix(digest, bounds[page]);
          page = page + 1;
        }
        atlas = atlas + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
