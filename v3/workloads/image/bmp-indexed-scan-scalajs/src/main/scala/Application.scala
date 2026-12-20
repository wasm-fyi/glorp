import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_bitmap = new Array[Int](12000)

  private def p_write16(v_pos: Int, v_value: Int): Unit = {
    v_bitmap(v_pos) = (v_value % 256)
    v_bitmap((v_pos + 1)) = (v_value / 256)
    ()
  }

  private def p_write32(v_pos: Int, v_value: Int): Unit = {
    var v_low = (v_value % 65536)
    if ((v_low < 0)) {
      v_low += 65536
    }
    var v_high = ((v_value - v_low) / 65536)
    if ((v_high < 0)) {
      v_high += 65536
    }
    p_write16(v_pos, v_low)
    p_write16((v_pos + 2), v_high)
    ()
  }

  private def p_read16(v_pos: Int): Int = {
    return (v_bitmap(v_pos) + (256 * v_bitmap((v_pos + 1))))
  }

  private def p_read32(v_pos: Int): Int = {
    var v_high = p_read16((v_pos + 2))
    if ((v_high > 32767)) {
      v_high -= 65536
    }
    return (p_read16(v_pos) + (65536 * v_high))
  }

  private def p_encode(v_width: Int, v_height: Int, v_scene: Int): Unit = {
    var v_stride = (((v_width + 3) / 4) * 4)
    var v_offset = 310
    p_write16(0, 19778)
    p_write32(2, (v_offset + (v_stride * v_height)))
    p_write32(10, v_offset)
    p_write32(14, 40)
    p_write32(18, v_width)
    var v_signedRows = (if (((v_scene % 2) == 0)) (-v_height) else v_height)
    p_write32(22, v_signedRows)
    p_write16(26, 1)
    p_write16(28, 8)
    p_write32(46, 64)
    locally {
      var v_color = 0
      while ((v_color < 64)) {
        var v_entry = (54 + (4 * v_color))
        v_bitmap(v_entry) = (((v_color * 23) + (v_scene * 17)) % 256)
        v_bitmap((v_entry + 1)) = (((v_color * 13) + (v_scene * 11)) % 256)
        v_bitmap((v_entry + 2)) = (((v_color * 19) + (v_scene * 7)) % 256)
        v_color += 1
      }
    }
    locally {
      var v_y = 0
      while ((v_y < v_height)) {
        var v_physical = (if ((v_signedRows < 0)) v_y else ((v_height - 1) - v_y))
        var v_row = (v_offset + (v_stride * v_physical))
        locally {
          var v_x = 0
          while ((v_x < v_width)) {
            v_bitmap((v_row + v_x)) = ((((((v_x / 7) * 13) + ((v_y / 5) * 19)) + (v_x * v_y)) + (5 * v_scene)) % 64)
            v_x += 1
          }
        }
        v_y += 1
      }
    }
    ()
  }

  private def p_scan(v_seed: Int): Int = {
    if (((p_read16(0) != 19778) || (p_read16(28) != 8))) {
      return (-1)
    }
    var v_width = p_read32(18)
    var v_rows = p_read32(22)
    var v_index = p_read32(10)
    var v_base = (14 + p_read32(14))
    var v_stride = (((v_width + 3) / 4) * 4)
    var v_height = (if ((v_rows < 0)) (-v_rows) else v_rows)
    var v_digest = v_seed
    locally {
      var v_y = 0
      while ((v_y < v_height)) {
        var v_physical = (if ((v_rows < 0)) v_y else ((v_height - 1) - v_y))
        var v_row = (v_index + (v_stride * v_physical))
        locally {
          var v_x = 0
          while ((v_x < v_width)) {
            var v_color = (v_base + (4 * v_bitmap((v_row + v_x))))
            var v_light = (((((29 * v_bitmap(v_color)) + (150 * v_bitmap((v_color + 1)))) + (77 * v_bitmap((v_color + 2)))) + 128) / 256)
            v_digest = ((((31 * v_digest) + v_light) + ((v_x + (2 * v_y)) % 37)) % 16777213)
            v_x += 1
          }
        }
        v_y += 1
      }
    }
    return v_digest
  }

  @WasmExport("benchmark")
  def benchmark(): Int = {
    var v_digest = 17
    locally {
      var v_scene = 0
      while ((v_scene < 47)) {
        p_encode((29 + ((17 * v_scene) % 91)), (37 + ((11 * v_scene) % 49)), v_scene)
        v_digest = p_scan(v_digest)
        v_scene += 1
      }
    }
    return v_digest
  }
}
