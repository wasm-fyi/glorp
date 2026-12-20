import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_terrain = new Array[Int](2912)
  private val v_cost = new Array[Int](2912)
  private val v_forward = new Array[Int](2912)
  private val v_backward = new Array[Int](2912)
  private val v_bucketHead = new Array[Int](8192)

  private def p_unlink(v_pixel: Int, v_rank: Int): Unit = {
    var v_predecessor = v_backward(v_pixel)
    var v_successor = v_forward(v_pixel)
    if ((v_predecessor >= 0)) {
      v_forward(v_predecessor) = v_successor
    } else {
      v_bucketHead(v_rank) = v_successor
    }
    if ((v_successor >= 0)) {
      v_backward(v_successor) = v_predecessor
    }
    ()
  }

  private def p_enqueue(v_pixel: Int, v_rank: Int): Unit = {
    var v_next = v_bucketHead(v_rank)
    if ((v_next >= 0)) {
      v_backward(v_next) = v_pixel
    }
    v_backward(v_pixel) = (-1)
    v_forward(v_pixel) = v_next
    v_bucketHead(v_rank) = v_pixel
    v_cost(v_pixel) = v_rank
    ()
  }

  private def p_relax(v_pixel: Int, v_basin: Int, v_label: Int): Unit = {
    var v_barrier = (if ((v_terrain(v_pixel) > v_basin)) v_terrain(v_pixel) else v_basin)
    var v_trial = ((16 * v_barrier) + v_label)
    var v_previous = v_cost(v_pixel)
    if ((v_trial < v_previous)) {
      if ((v_previous < 8192)) {
        p_unlink(v_pixel, v_previous)
      }
      p_enqueue(v_pixel, v_trial)
    }
    ()
  }

  @WasmExport("benchmark")
  def benchmark(): Int = {
    var v_digest = 17
    locally {
      var v_scene = 0
      while ((v_scene < 28)) {
        locally {
          var v_bucket = 0
          while ((v_bucket < 8192)) {
            v_bucketHead(v_bucket) = (-1)
            v_bucket += 1
          }
        }
        locally {
          var v_cell = 0
          while ((v_cell < 2912)) {
            var v_y = (v_cell / 56)
            var v_x = (v_cell % 56)
            var v_dx = (v_x - (17 + (v_scene % 19)))
            var v_dy = (v_y - (19 + (v_scene % 11)))
            v_terrain(v_cell) = ((((((v_dx * v_dx) + (v_dy * v_dy)) + ((v_x * v_y) * 3)) + (v_x * 13)) + (v_y * 17)) % 503)
            v_cost(v_cell) = 8192
            v_cell += 1
          }
        }
        locally {
          var v_label = 1
          while ((v_label <= 8)) {
            var v_seed = (((v_label * 173) + (v_scene * 37)) % 2912)
            p_enqueue(v_seed, ((16 * v_terrain(v_seed)) + v_label))
            v_label += 1
          }
        }
        locally {
          var v_rank = 0
          while ((v_rank < 8192)) {
            locally {
              while ((v_bucketHead(v_rank) >= 0)) {
                var v_cell = v_bucketHead(v_rank)
                var v_x = (v_cell % 56)
                var v_y = (v_cell / 56)
                var v_basin = (v_rank / 16)
                var v_label = (v_rank % 16)
                p_unlink(v_cell, v_rank)
                if ((v_x != 0)) {
                  p_relax((v_cell - 1), v_basin, v_label)
                }
                if ((v_x < 55)) {
                  p_relax((v_cell + 1), v_basin, v_label)
                }
                if ((v_y != 0)) {
                  p_relax((v_cell - 56), v_basin, v_label)
                }
                if ((v_y < 51)) {
                  p_relax((v_cell + 56), v_basin, v_label)
                }
              }
            }
            v_rank += 1
          }
        }
        var v_boundary = 0
        locally {
          var v_cell = 0
          while ((v_cell < 2912)) {
            var v_label = (v_cost(v_cell) % 16)
            if ((((v_cell % 56) < 55) && (v_label != (v_cost((v_cell + 1)) % 16)))) {
              v_boundary += 1
            }
            if ((((v_cell / 56) < 51) && (v_label != (v_cost((v_cell + 56)) % 16)))) {
              v_boundary += 1
            }
            v_digest = ((((v_digest * 31) + (71 * v_label)) + (v_cost(v_cell) / 16)) % 16777213)
            v_cell += 1
          }
        }
        v_digest = ((((31 * v_digest) + v_boundary) + v_scene) % 16777213)
        v_scene += 1
      }
    }
    return v_digest
  }
}
