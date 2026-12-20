import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_text = new Array[Int](512)
  private val v_rows = new Array[Int](512)
  private val v_temporary = new Array[Int](512)
  private val v_classes = new Array[Int](512)
  private val v_nextClass = new Array[Int](512)
  private val v_counts = new Array[Int](512)
  private val v_column = new Array[Int](512)
  private val v_mapping = new Array[Int](512)

  private def p_offsets(v_size: Int): Unit = {
    var v_previous = 0
    locally {
      var v_i = 0
      while ((v_i < v_size)) {
        var v_old = v_counts(v_i)
        v_counts(v_i) = v_previous
        v_previous += v_old
        v_i += 1
      }
    }
    ()
  }

  private def p_transform(v_length: Int): Int = {
    locally {
      var v_shift = 0
      while ((v_shift < v_length)) {
        v_classes(v_shift) = v_text(v_shift)
        v_shift += 1
      }
    }
    var v_bound = 128
    var v_width = 1
    locally {
      while ((v_width < v_length)) {
        locally {
          var v_i = 0
          while ((v_i < v_bound)) {
            v_counts(v_i) = 0
            v_i += 1
          }
        }
        locally {
          var v_i = 0
          while ((v_i < v_length)) {
            v_counts(v_classes(((v_i + v_width) % v_length))) += 1
            v_i += 1
          }
        }
        p_offsets(v_bound)
        locally {
          var v_i = 0
          while ((v_i < v_length)) {
            var v_key = v_classes(((v_i + v_width) % v_length))
            v_temporary(v_counts(v_key)) = v_i
            v_counts(v_key) += 1
            v_i += 1
          }
        }
        locally {
          var v_i = 0
          while ((v_i < v_bound)) {
            v_counts(v_i) = 0
            v_i += 1
          }
        }
        locally {
          var v_i = 0
          while ((v_i < v_length)) {
            v_counts(v_classes(v_temporary(v_i))) += 1
            v_i += 1
          }
        }
        p_offsets(v_bound)
        locally {
          var v_i = 0
          while ((v_i < v_length)) {
            var v_row = v_temporary(v_i)
            var v_key = v_classes(v_row)
            v_rows(v_counts(v_key)) = v_row
            v_counts(v_key) += 1
            v_i += 1
          }
        }
        var v_group = 0
        v_nextClass(v_rows(0)) = v_group
        locally {
          var v_i = 1
          while ((v_i < v_length)) {
            var v_a = v_rows((v_i - 1))
            var v_b = v_rows(v_i)
            if (((v_classes(v_a) != v_classes(v_b)) || (v_classes(((v_a + v_width) % v_length)) != v_classes(((v_b + v_width) % v_length))))) {
              v_group += 1
            }
            v_nextClass(v_b) = v_group
            v_i += 1
          }
        }
        v_bound = (v_group + 1)
        locally {
          var v_i = 0
          while ((v_i < v_length)) {
            v_classes(v_i) = v_nextClass(v_i)
            v_i += 1
          }
        }
        v_width *= 2
      }
    }
    var v_origin = (-1)
    locally {
      var v_row = 0
      while ((v_row < v_length)) {
        var v_shift = v_rows(v_row)
        v_column(v_row) = v_text((((v_shift + v_length) - 1) % v_length))
        if ((v_shift == 0)) {
          v_origin = v_row
        }
        v_row += 1
      }
    }
    return v_origin
  }

  private def p_invert(v_length: Int, v_origin: Int): Boolean = {
    locally {
      var v_letter = 0
      while ((v_letter < 128)) {
        v_counts(v_letter) = 0
        v_letter += 1
      }
    }
    locally {
      var v_i = 0
      while ((v_i < v_length)) {
        v_counts(v_column(v_i)) += 1
        v_i += 1
      }
    }
    p_offsets(128)
    locally {
      var v_i = 0
      while ((v_i < v_length)) {
        var v_letter = v_column(v_i)
        v_mapping(v_i) = v_counts(v_letter)
        v_counts(v_letter) += 1
        v_i += 1
      }
    }
    var v_row = v_origin
    locally {
      var v_pos = (v_length - 1)
      while ((v_pos >= 0)) {
        if ((v_text(v_pos) != v_column(v_row))) {
          return false
        }
        v_row = v_mapping(v_row)
        v_pos -= 1
      }
    }
    return true
  }

  @WasmExport("benchmark")
  def benchmark(): Int = {
    var v_digest = 17
    locally {
      var v_block = 0
      while ((v_block < 211)) {
        var v_size = (257 + (((v_block * 137) + ((v_block / 7) * 71)) % 255))
        locally {
          var v_offset = 0
          while ((v_offset < (v_size - 1))) {
            var v_segment = (v_offset / 31)
            v_text(v_offset) = (21 + ((((v_segment * 29) + (v_block * 37)) + ((v_offset % 31) * (1 + (v_segment % 5)))) % 97))
            v_offset += 1
          }
        }
        v_text((v_size - 1)) = 0
        var v_origin = p_transform(v_size)
        if (((v_origin < 0) || (!p_invert(v_size, v_origin)))) {
          return (-1)
        }
        v_digest = p_modFold(v_digest, v_origin)
        locally {
          var v_i = 0
          while ((v_i < v_size)) {
            v_digest = p_modFold(v_digest, (v_column(v_i) + (v_i % 17)))
            v_i += 1
          }
        }
        v_block += 1
      }
    }
    return v_digest
  }

  private def p_modFold(v_digest: Int, v_value: Int): Int = {
    return (((31 * v_digest) + v_value) % 16777213)
  }
}
