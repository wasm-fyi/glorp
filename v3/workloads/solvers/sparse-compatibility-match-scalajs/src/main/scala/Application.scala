import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_links = new Array[Int](108)
  private val v_assigned = new Array[Int](9)
  private val v_explored = new Array[Int](9)

  private def p_augment(v_item: Int, v_tag: Int): Boolean = {
    locally {
      var v_crate = 0
      while ((v_crate < 9)) {
        var advance1 = true
        if (((v_links(((v_item * 9) + v_crate)) == 0) || (v_explored(v_crate) == v_tag))) {
          advance1 = false
        }
        if (advance1) {
          v_explored(v_crate) = v_tag
          var v_before = v_assigned(v_crate)
          if (((v_before == (-1)) || p_augment(v_before, v_tag))) {
            v_assigned(v_crate) = v_item
            return true
          }
        }
        v_crate += 1
      }
    }
    return false
  }

  @WasmExport("benchmark")
  def benchmark(): Int = {
    var v_digest = 17
    locally {
      var v_load = 0
      while ((v_load < 628)) {
        locally {
          var v_crate = 0
          while ((v_crate < 9)) {
            v_assigned(v_crate) = (-1)
            v_explored(v_crate) = 0
            v_crate += 1
          }
        }
        locally {
          var v_item = 0
          while ((v_item < 12)) {
            locally {
              var v_crate = 0
              while ((v_crate < 9)) {
                var v_compatible = ((((((v_item * 7) + (v_crate * 19)) + (v_load * 3)) + (v_item * v_crate)) % 43) < (6 + (((v_load / 31) + v_crate) % 12)))
                v_links(((v_item * 9) + v_crate)) = (if (v_compatible) 1 else 0)
                v_crate += 1
              }
            }
            v_item += 1
          }
        }
        var v_placed = 0
        locally {
          var v_item = 0
          while ((v_item < 12)) {
            if (p_augment(v_item, (v_item + 1))) {
              v_placed += 1
            }
            v_digest = ((((v_digest * 31) + (7 * v_placed)) + v_item) % 16777213)
            v_item += 1
          }
        }
        v_load += 1
      }
    }
    return v_digest
  }
}
