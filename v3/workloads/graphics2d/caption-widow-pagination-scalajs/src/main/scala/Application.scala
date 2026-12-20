import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_page_lines = new Array[Int](256)

  @WasmExport("benchmark")
  def benchmark(): Int = {
    var v_digest = 17
    locally {
      var v_chapter = 0
      while ((v_chapter < 47)) {
        var v_page = 0
        var v_occupied = 0
        var v_max_lines = (29 + (v_chapter % 12))
        locally {
          var v_paragraph = 0
          while ((v_paragraph < 150)) {
            var v_lines = (2 + ((((v_paragraph * 17) + ((v_paragraph / 7) * 29)) + (v_chapter * 17)) % 52))
            locally {
              while ((v_lines > 0)) {
                var advance3 = true
                var v_left = (v_max_lines - v_occupied)
                if ((v_left < 2)) {
                  v_page_lines(v_page) = v_occupied
                  v_page += 1
                  v_occupied = 0
                  advance3 = false
                }
                if (advance3) {
                  if ((v_lines <= v_left)) {
                    v_occupied += v_lines
                    v_lines = 0
                  } else {
                    var v_take = (if (((v_lines - v_left) == 1)) (v_left - 1) else v_left)
                    if ((v_take >= 2)) {
                      v_occupied += v_take
                      v_lines -= v_take
                    }
                    v_page_lines(v_page) = v_occupied
                    v_page += 1
                    v_occupied = 0
                  }
                }
              }
            }
            if (((v_occupied > 0) && (v_occupied < v_max_lines))) {
              v_occupied += 1
            }
            v_paragraph += 1
          }
        }
        v_page_lines(v_page) = v_occupied
        locally {
          var v_index = 0
          while ((v_index < (v_page + 1))) {
            v_digest = ((((v_digest * 31) + (13 * v_page_lines(v_index))) + v_index) % 16777213)
            v_index += 1
          }
        }
        v_chapter += 1
      }
    }
    return v_digest
  }
}
