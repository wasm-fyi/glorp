import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_drawing = new Array[Int](384)
  private val v_encoded = new Array[Int](480)
  private val v_digits = new Array[Int](5)

  private def p_encode(v_length: Int): Int = {
    var v_used = 0
    locally {
      var v_offset = 0
      while ((v_offset < v_length)) {
        var v_available = (v_length - v_offset)
        var v_count = (if ((v_available > 4)) 4 else v_available)
        var v_nonzero = 0
        locally {
          var v_digit = 0
          while ((v_digit < 5)) {
            v_digits(v_digit) = 0
            v_digit += 1
          }
        }
        locally {
          var v_octet = 0
          while ((v_octet < 4)) {
            var v_carry = (if ((v_octet < v_count)) v_drawing((v_offset + v_octet)) else 0)
            v_nonzero += v_carry
            locally {
              var v_digit = 4
              while ((v_digit >= 0)) {
                var v_amount = ((256 * v_digits(v_digit)) + v_carry)
                v_digits(v_digit) = (v_amount % 85)
                v_carry = (v_amount / 85)
                v_digit -= 1
              }
            }
            v_octet += 1
          }
        }
        if (((v_nonzero == 0) && (v_count == 4))) {
          v_encoded(v_used) = 122
          v_used += 1
        } else {
          locally {
            var v_digit = 0
            while ((v_digit < (v_count + 1))) {
              v_encoded(v_used) = (33 + v_digits(v_digit))
              v_used += 1
              v_digit += 1
            }
          }
        }
        v_offset += 3
        v_offset += 1
      }
    }
    return v_used
  }

  @WasmExport("benchmark")
  def benchmark(): Int = {
    var v_digest = 17
    locally {
      var v_page = 0
      while ((v_page < 253)) {
        var v_length = (39 + (((71 * v_page) + (29 * (v_page / 7))) % 319))
        locally {
          var v_pos = 0
          while ((v_pos < v_length)) {
            var v_word = (v_pos / 4)
            var v_value = (if ((((v_word + (3 * v_page)) % 11) < 2)) 0 else ((((19 * v_pos) + (11 * v_page)) + (31 * v_word)) % 256))
            v_drawing(v_pos) = v_value
            v_pos += 1
          }
        }
        var v_used = p_encode(v_length)
        locally {
          var v_i = 0
          while ((v_i < v_used)) {
            v_digest = ((((31 * v_digest) + v_encoded(v_i)) + (v_i % 17)) % 16777213)
            v_i += 1
          }
        }
        v_digest = (((31 * v_digest) + v_used) % 16777213)
        v_page += 1
      }
    }
    return v_digest
  }
}
