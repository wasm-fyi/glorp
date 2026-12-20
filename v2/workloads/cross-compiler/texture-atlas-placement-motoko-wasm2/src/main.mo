import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Packs sprite rectangles into texture pages by skyline search with rotation and contact-based tie-breaking.
let columns = Prim.Array_init<Int32>(384, 0);
let bounds = Prim.Array_init<Int32>(4, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var atlas : Int32 = 0;
  while (atlas < 12) {
    var x : Int32 = 0;
    while (x < 384) {
      columns[toIndex(x)] := 0;
      x := x + 1;
    };
    var page : Int32 = 0;
    while (page < 4) {
      bounds[toIndex(page)] := 0;
      page := page + 1;
    };
    var sprite : Int32 = 0;
    while (sprite < 120) {
      var natural_w : Int32 = 5 + (sprite * 71 + (sprite / 9) * 19 + atlas * 31) % 29;
      var natural_h : Int32 = 4 + (sprite * 31 + (sprite / 11) * 47 + atlas * 17) % 31;
      var winner_page : Int32 = 4;
      var winner_x : Int32 = 0;
      var winner_y : Int32 = 0;
      var winner_w : Int32 = 0;
      var winner_h : Int32 = 0;
      var best : Int32 = 999999;
      var contact : Int32 = 999999;
      page := 0;
      while (page < 4) {
        var rotate : Int32 = 0;
        while (rotate < 2) {
          var width : Int32 = natural_w;
          var height : Int32 = natural_h;
          if (rotate == 1) {
            width := natural_h;
            height := natural_w;
          };
          x := 0;
          while (x + width <= 96) {
            var base : Int32 = page * 96 + x;
            var y : Int32 = 0;
            var sum : Int32 = 0;
            var col : Int32 = 0;
            while (col < width) {
              var level : Int32 = columns[toIndex(base + col)];
              if (level > y) {
                y := level;
              };
              sum := sum + level;
              col := col + 1;
            };
            var top : Int32 = y + height;
            var gap : Int32 = width * y - sum;
            if (top <= 384 and (top < best or (top == best and gap < contact))) {
              best := top;
              contact := gap;
              winner_page := page;
              winner_x := x;
              winner_y := y;
              winner_w := width;
              winner_h := height;
            };
            x := x + 4;
          };
          rotate := rotate + 1;
        };
        page := page + 1;
      };
      digest := mix(digest, winner_page);
      if (winner_page < 4) {
        digest := mix(digest, winner_x);
        digest := mix(digest, winner_y);
        digest := mix(digest, winner_w * 64 + winner_h);
        var col : Int32 = 0;
        while (col < winner_w) {
          columns[toIndex(winner_page * 96 + winner_x + col)] := best;
          col := col + 1;
        };
        if (best > bounds[toIndex(winner_page)]) {
          bounds[toIndex(winner_page)] := best;
        };
      };
      sprite := sprite + 1;
    };
    page := 0;
    while (page < 4) {
      digest := mix(digest, bounds[toIndex(page)]);
      page := page + 1;
    };
    atlas := atlas + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
