import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_frame = new Array[Int](600)
  private val v_encoded = new Array[Int](1204)

  private def p_write_frame(v_length: Int): Int = {
    var v_destination = 0
    v_encoded(v_destination) = 192
    v_destination += 1
    locally {
      var v_i = 0
      while ((v_i < v_length)) {
        var v_value = v_frame(v_i)
        if (((v_value == 192) || (v_value == 219))) {
          v_encoded(v_destination) = 219
          v_destination += 1
          v_encoded(v_destination) = (if ((v_value == 192)) 220 else 221)
        } else {
          v_encoded(v_destination) = v_value
        }
        v_destination += 1
        v_i += 1
      }
    }
    v_encoded(v_destination) = 192
    return (v_destination + 1)
  }

  private def p_decode_frame(v_size: Int, v_digest_before: Int): Int = {
    var v_cursor = 1
    var v_decoded = 0
    var v_digest = v_digest_before
    locally {
      while ((v_cursor < (v_size - 1))) {
        var v_value = v_encoded(v_cursor)
        v_cursor += 1
        if ((v_value == 219)) {
          var v_marker = v_encoded(v_cursor)
          v_cursor += 1
          if ((v_marker == 220)) {
            v_value = 192
          } else {
            if ((v_marker == 221)) {
              v_value = 219
            } else {
              return (-1)
            }
          }
        }
        if ((v_frame(v_decoded) != v_value)) {
          return (-1)
        }
        v_digest = ((((v_digest * 31) + v_value) + (v_decoded % 29)) % 16777213)
        v_decoded += 1
      }
    }
    return ((((v_digest * 31) + (v_size * 11)) + v_decoded) % 16777213)
  }

  @WasmExport("benchmark")
  def benchmark(): Int = {
    var v_digest = 17
    locally {
      var v_packet = 0
      while ((v_packet < 321)) {
        var v_length = (19 + (((v_packet * 41) + ((v_packet / 7) * 13)) % 552))
        locally {
          var v_index = 0
          while ((v_index < v_length)) {
            var v_number = ((((v_index * 13) + ((v_index / 17) * 31)) + (v_packet * 7)) % 256)
            v_frame(v_index) = (if (((v_index % 47) == 7)) 192 else v_number)
            v_index += 1
          }
        }
        var v_encoded_size = p_write_frame(v_length)
        v_digest = p_decode_frame(v_encoded_size, v_digest)
        v_packet += 1
      }
    }
    return v_digest
  }
}
