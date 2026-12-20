import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_left = new Array[Int](112)
  private val v_top = new Array[Int](112)
  private val v_wide = new Array[Int](112)
  private val v_high = new Array[Int](112)
  private val v_score = new Array[Int](112)

  private def p_overlap(v_a: Int, v_b: Int): Boolean = {
    var v_lo_x = (if ((v_left(v_a) > v_left(v_b))) v_left(v_a) else v_left(v_b))
    var v_lo_y = (if ((v_top(v_a) > v_top(v_b))) v_top(v_a) else v_top(v_b))
    var v_edge_a = (v_left(v_a) + v_wide(v_a))
    var v_edge_b = (v_left(v_b) + v_wide(v_b))
    var v_hi_x = (if ((v_edge_a < v_edge_b)) v_edge_a else v_edge_b)
    var v_base_a = (v_top(v_a) + v_high(v_a))
    var v_base_b = (v_top(v_b) + v_high(v_b))
    var v_hi_y = (if ((v_base_a < v_base_b)) v_base_a else v_base_b)
    if (((v_hi_x <= v_lo_x) || (v_hi_y <= v_lo_y))) {
      return false
    }
    var v_common = ((v_hi_x - v_lo_x) * (v_hi_y - v_lo_y))
    var v_combined = (((v_wide(v_a) * v_high(v_a)) + (v_wide(v_b) * v_high(v_b))) - v_common)
    return ((v_common * 5) > (2 * v_combined))
  }

  @WasmExport("benchmark")
  def benchmark(): Int = {
    var v_digest = 17
    locally {
      var v_frame = 0
      while ((v_frame < 157)) {
        locally {
          var v_candidate = 0
          while ((v_candidate < 112)) {
            var v_cluster = (v_candidate % 13)
            v_left(v_candidate) = ((((v_cluster * 71) + (v_frame * 17)) % 190) + ((v_candidate / 13) * 2))
            v_top(v_candidate) = ((((v_cluster * 29) + (v_frame * 41)) % 128) + ((v_candidate / 13) * 3))
            v_wide(v_candidate) = (17 + (((v_candidate * 11) + (v_frame * 7)) % 33))
            v_high(v_candidate) = (15 + (((v_candidate * 13) + (v_frame * 17)) % 34))
            v_score(v_candidate) = (1 + ((((v_candidate * 29) + (v_frame * 31)) + ((v_candidate / 11) * 19)) % 1000))
            v_candidate += 1
          }
        }
        locally {
          var v_iteration_0 = 0
          var running3 = true
          while (running3 && (v_iteration_0 < 112)) {
            var v_winner = (-1)
            var v_best = 0
            locally {
              var v_candidate = 0
              while ((v_candidate < 112)) {
                if ((v_score(v_candidate) > v_best)) {
                  v_best = v_score(v_candidate)
                  v_winner = v_candidate
                }
                v_candidate += 1
              }
            }
            if ((v_winner < 0)) {
              running3 = false
            }
            if (running3) {
              v_digest = ((((v_digest * 31) + (3 * v_winner)) + (7 * v_best)) % 16777213)
              v_score(v_winner) = 0
              locally {
                var v_candidate = 0
                while ((v_candidate < 112)) {
                  if (((v_score(v_candidate) > 0) && p_overlap(v_winner, v_candidate))) {
                    v_score(v_candidate) = 0
                  }
                  v_candidate += 1
                }
              }
            }
            if (running3) {
              v_iteration_0 += 1
            }
          }
        }
        v_frame += 1
      }
    }
    return v_digest
  }
}
