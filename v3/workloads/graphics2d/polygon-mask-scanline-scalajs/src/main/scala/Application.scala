import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_x = new Array[Int](12)
  private val v_y = new Array[Int](12)
  private val v_crossing = new Array[Int](12)
  private val v_raster = new Array[Int](4608)

  private def p_blend(v_asset: Int, v_layer: Int): Unit = {
    var v_cx = (38 + (((v_asset * 7) + (v_layer * 3)) % 18))
    var v_cy = (18 + (((v_asset * 7) + (v_layer * 5)) % 12))
    var v_outer = (10 + (((v_asset * 11) + (v_layer * 7)) % 17))
    var v_inner = (4 + (((v_asset * 13) + (v_layer * 2)) % 8))
    v_x(0) = (v_cx - v_outer)
    v_y(0) = (v_cy - 2)
    v_x(1) = (v_cx - v_inner)
    v_y(1) = (v_cy - 4)
    v_x(2) = (v_cx - ((v_outer * 2) / 3))
    v_y(2) = (v_cy - ((v_outer * 2) / 3))
    v_x(3) = v_cx
    v_y(3) = (v_cy - v_inner)
    v_x(4) = (v_cx + ((v_outer * 2) / 3))
    v_y(4) = (v_cy - ((v_outer * 2) / 3))
    v_x(5) = (v_cx + v_inner)
    v_y(5) = (v_cy - 3)
    v_x(6) = (v_cx + v_outer)
    v_y(6) = v_cy
    v_x(7) = (v_cx + v_inner)
    v_y(7) = (v_cy + 3)
    v_x(8) = (v_cx + ((v_outer * 2) / 3))
    v_y(8) = (v_cy + ((v_outer * 2) / 3))
    v_x(9) = v_cx
    v_y(9) = (v_cy + v_inner)
    v_x(10) = (v_cx - ((v_outer * 2) / 3))
    v_y(10) = (v_cy + ((v_outer * 2) / 3))
    v_x(11) = (v_cx - v_inner)
    v_y(11) = (v_cy + 4)
    var v_opacity = (47 + (((v_asset * 5) + (v_layer * 23)) % 128))
    var v_foreground = (64 + (((v_asset * 13) + (v_layer * 31)) % 192))
    locally {
      var v_row = 0
      while ((v_row < 48)) {
        var v_hits = 0
        var v_ordinate = ((v_row * 2) + 1)
        locally {
          var v_edge = 0
          while ((v_edge < 12)) {
            var v_next = ((v_edge + 1) % 12)
            var v_lower = v_edge
            var v_upper = v_next
            if ((v_y(v_lower) > v_y(v_upper))) {
              v_lower = v_next
              v_upper = v_edge
            }
            if ((((2 * v_y(v_lower)) <= v_ordinate) && (v_ordinate < (2 * v_y(v_upper))))) {
              var v_height = (2 * (v_y(v_upper) - v_y(v_lower)))
              var v_numerator = (((2 * v_x(v_lower)) * v_height) + ((2 * (v_x(v_upper) - v_x(v_lower))) * (v_ordinate - (2 * v_y(v_lower)))))
              var v_boundary = (((v_numerator + v_height) - 1) / (2 * v_height))
              var v_spot = v_hits
              locally {
                while (((v_spot > 0) && (v_boundary < v_crossing((v_spot - 1))))) {
                  v_crossing(v_spot) = v_crossing((v_spot - 1))
                  v_spot -= 1
                }
              }
              v_crossing(v_spot) = v_boundary
              v_hits += 1
            }
            v_edge += 1
          }
        }
        var v_leftEdge = 0
        locally {
          while (((v_leftEdge + 1) < v_hits)) {
            locally {
              var v_column = v_crossing(v_leftEdge)
              while ((v_column < v_crossing((v_leftEdge + 1)))) {
                var v_cell = ((v_row * 96) + v_column)
                v_raster(v_cell) = ((((v_raster(v_cell) * (255 - v_opacity)) + (v_foreground * v_opacity)) + 127) / 255)
                v_column += 1
              }
            }
            v_leftEdge += 2
          }
        }
        v_row += 1
      }
    }
    ()
  }

  @WasmExport("benchmark")
  def benchmark(): Int = {
    var v_digest = 17
    locally {
      var v_asset = 0
      while ((v_asset < 31)) {
        locally {
          var v_cell = 0
          while ((v_cell < 4608)) {
            v_raster(v_cell) = (((((v_cell % 96) * 3) + ((v_cell / 96) * 7)) + (v_asset * 13)) % 53)
            v_cell += 1
          }
        }
        locally {
          var v_layer = 0
          while ((v_layer < 8)) {
            p_blend(v_asset, v_layer)
            v_layer += 1
          }
        }
        locally {
          var v_cell = 0
          while ((v_cell < 4608)) {
            v_digest = ((((v_digest * 31) + v_raster(v_cell)) + (v_cell % 17)) % 16777213)
            v_cell += 1
          }
        }
        v_asset += 1
      }
    }
    return v_digest
  }
}
