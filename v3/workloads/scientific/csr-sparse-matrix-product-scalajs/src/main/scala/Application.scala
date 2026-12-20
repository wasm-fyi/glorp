import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_aOffset = new Array[Int](45)
  private val v_aColumn = new Array[Int](2508)
  private val v_aValue = new Array[Int](2508)
  private val v_bOffset = new Array[Int](58)
  private val v_bColumn = new Array[Int](2793)
  private val v_bValue = new Array[Int](2793)
  private val v_accum = new Array[Int](49)
  private val v_stamp = new Array[Int](49)

  @WasmExport("benchmark")
  def benchmark(): Int = {
    var v_digest = 17
    locally {
      var v_epoch = 0
      while ((v_epoch < 71)) {
        var v_filled = 0
        locally {
          var v_row = 0
          while ((v_row < 44)) {
            v_aOffset(v_row) = v_filled
            locally {
              var v_col = 0
              while ((v_col < 57)) {
                var v_gate = (((((37 * v_row) + (19 * v_col)) + (11 * v_epoch)) + (v_row * v_col)) % 53)
                if ((v_gate < 13)) {
                  v_aColumn(v_filled) = v_col
                  v_aValue(v_filled) = (((((31 * v_row) + (61 * v_col)) + (17 * v_epoch)) % 25) - 12)
                  v_filled += 1
                }
                v_col += 1
              }
            }
            v_row += 1
          }
        }
        v_aOffset(44) = v_filled
        v_filled = 0
        locally {
          var v_row = 0
          while ((v_row < 57)) {
            v_bOffset(v_row) = v_filled
            locally {
              var v_col = 0
              while ((v_col < 49)) {
                var v_gate = (((((61 * v_row) + (11 * v_col)) + (17 * v_epoch)) + (v_row * v_col)) % 67)
                if ((v_gate < 15)) {
                  v_bColumn(v_filled) = v_col
                  v_bValue(v_filled) = (((((13 * v_row) + (29 * v_col)) + (37 * v_epoch)) % 31) - 15)
                  v_filled += 1
                }
                v_col += 1
              }
            }
            v_row += 1
          }
        }
        v_bOffset(57) = v_filled
        locally {
          var v_col = 0
          while ((v_col < 49)) {
            v_stamp(v_col) = (-1)
            v_col += 1
          }
        }
        locally {
          var v_row = 0
          while ((v_row < 44)) {
            locally {
              var v_p = v_aOffset(v_row)
              while ((v_p < v_aOffset((v_row + 1)))) {
                var v_inner = v_aColumn(v_p)
                locally {
                  var v_q = v_bOffset(v_inner)
                  while ((v_q < v_bOffset((v_inner + 1)))) {
                    var v_column = v_bColumn(v_q)
                    if ((v_stamp(v_column) != v_row)) {
                      v_stamp(v_column) = v_row
                      v_accum(v_column) = 0
                    }
                    v_accum(v_column) += (v_aValue(v_p) * v_bValue(v_q))
                    v_q += 1
                  }
                }
                v_p += 1
              }
            }
            var v_count = 0
            locally {
              var v_col = 0
              while ((v_col < 49)) {
                if (((v_stamp(v_col) == v_row) && (v_accum(v_col) != 0))) {
                  v_count += 1
                  v_digest = (((((31 * v_digest) + 60001) + v_accum(v_col)) + (31 * v_col)) % 16777213)
                }
                v_col += 1
              }
            }
            v_digest = ((((31 * v_digest) + v_count) + (7 * v_row)) % 16777213)
            v_row += 1
          }
        }
        v_epoch += 1
      }
    }
    return v_digest
  }
}
