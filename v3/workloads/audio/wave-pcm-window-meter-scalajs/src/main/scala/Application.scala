import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_wave = new Array[Int](2800)

  private def p_eightBits(v_pos: Int, v_a: Int, v_b: Int, v_c: Int, v_d: Int): Unit = {
    v_wave(v_pos) = v_a
    v_wave((v_pos + 1)) = v_b
    v_wave((v_pos + 2)) = v_c
    v_wave((v_pos + 3)) = v_d
    ()
  }

  private def p_tagAt(v_pos: Int, v_a: Int, v_b: Int, v_c: Int, v_d: Int): Boolean = {
    return ((((v_wave(v_pos) == v_a) && (v_wave((v_pos + 1)) == v_b)) && (v_wave((v_pos + 2)) == v_c)) && (v_wave((v_pos + 3)) == v_d))
  }

  private def p_write16(v_pos: Int, v_value: Int): Unit = {
    var v_word = (if ((v_value < 0)) (v_value + 65536) else v_value)
    v_wave(v_pos) = (v_word % 256)
    v_wave((v_pos + 1)) = (v_word / 256)
    ()
  }

  private def p_write32(v_pos: Int, v_value: Int): Unit = {
    p_write16(v_pos, (v_value % 65536))
    p_write16((v_pos + 2), (v_value / 65536))
    ()
  }

  private def p_read16(v_pos: Int): Int = {
    return (v_wave(v_pos) + (256 * v_wave((v_pos + 1))))
  }

  private def p_read32(v_pos: Int): Int = {
    return (p_read16(v_pos) + (65536 * p_read16((v_pos + 2))))
  }

  private def p_encode(v_frames: Int, v_padding: Int, v_clip: Int): Int = {
    p_eightBits(0, 82, 73, 70, 70)
    p_eightBits(8, 87, 65, 86, 69)
    p_eightBits(12, 102, 109, 116, 32)
    p_write32(16, 16)
    p_write16(20, 1)
    p_write16(22, 2)
    p_write32(24, 48000)
    p_write32(28, 192000)
    p_write16(32, 4)
    p_write16(34, 16)
    p_eightBits(36, 74, 85, 78, 75)
    p_write32(40, v_padding)
    var v_start = ((44 + v_padding) + (v_padding % 2))
    p_eightBits(v_start, 100, 97, 116, 97)
    p_write32((v_start + 4), (v_frames * 4))
    locally {
      var v_frame = 0
      while ((v_frame < v_frames)) {
        var v_l = (((((v_frame * 137) + (v_clip * 91)) % 17001) - 8500) * (1 + ((v_frame / 101) % 3)))
        var v_r = (((((v_frame * 77) + (v_clip * 47)) % 15001) - 7500) * (1 + ((v_frame / 157) % 4)))
        var v_offset = ((v_start + 8) + (4 * v_frame))
        p_write16(v_offset, v_l)
        p_write16((v_offset + 2), v_r)
        v_frame += 1
      }
    }
    var v_end = ((v_start + 8) + (v_frames * 4))
    p_write32(4, (v_end - 8))
    return v_end
  }

  private def p_squareCross(v_magnitude: Int): Int = {
    var v_low = (v_magnitude % 256)
    return (((512 * (v_magnitude / 256)) * v_low) + (v_low * v_low))
  }

  private def p_rmsFloor(v_sumHigh: Int, v_sumLow: Int, v_count: Int): Int = {
    var v_lo = 0
    var v_hi = 32768
    locally {
      while (((v_hi - v_lo) > 1)) {
        var v_level = ((v_lo + v_hi) / 2)
        var v_upper = (v_level / 256)
        var v_cross = p_squareCross(v_level)
        var v_lowProduct = ((v_cross % 32768) * v_count)
        var v_highProduct = (((((2 * v_upper) * v_upper) + (v_cross / 32768)) * v_count) + (v_lowProduct / 32768))
        if (((v_highProduct < v_sumHigh) || ((v_highProduct == v_sumHigh) && ((v_lowProduct % 32768) <= v_sumLow)))) {
          v_lo = v_level
        } else {
          v_hi = v_level
        }
      }
    }
    return v_lo
  }

  private def p_meter(v_size: Int, v_seed: Int): Int = {
    if (((!p_tagAt(0, 82, 73, 70, 70)) || (!p_tagAt(8, 87, 65, 86, 69)))) {
      return (-1)
    }
    var v_channels = 0
    var v_offset = 12
    var v_digest = v_seed
    locally {
      while (((v_offset + 8) <= v_size)) {
        var v_chunk = v_offset
        var v_length = p_read32((v_chunk + 4))
        if ((v_length > ((v_size - v_offset) - 8))) {
          return (-1)
        }
        v_offset += 8
        if (p_tagAt(v_chunk, 102, 109, 116, 32)) {
          v_channels = p_read16((v_offset + 2))
          if (((v_channels != 2) || (p_read16((v_offset + 14)) != 16))) {
            return (-1)
          }
        } else {
          if ((p_tagAt(v_chunk, 100, 97, 116, 97) && (v_channels == 2))) {
            var v_sumLow = 0
            var v_sumHigh = 0
            var v_count = 0
            var v_peak = 0
            var v_bytes = (v_length / 2)
            locally {
              var v_i = 0
              while ((v_i < v_bytes)) {
                var v_word = p_read16((v_offset + (v_i * 2)))
                var v_magnitude = (if ((v_word > 32767)) (65536 - v_word) else v_word)
                var v_upper = (v_magnitude / 256)
                var v_cross = p_squareCross(v_magnitude)
                v_sumLow += (v_cross % 32768)
                v_sumHigh += ((((2 * v_upper) * v_upper) + (v_cross / 32768)) + (v_sumLow / 32768))
                v_sumLow %= 32768
                v_count += 1
                if ((v_magnitude > v_peak)) {
                  v_peak = v_magnitude
                }
                if (((v_count == 128) || ((v_i + 1) == v_bytes))) {
                  var v_rms = p_rmsFloor(v_sumHigh, v_sumLow, v_count)
                  v_digest = (((((31 * v_digest) + (7 * v_rms)) + v_peak) + v_count) % 16777213)
                  v_sumHigh = 0
                  v_sumLow = 0
                  v_count = 0
                  v_peak = 0
                }
                v_i += 1
              }
            }
          }
        }
        v_offset += (v_length + (v_length % 2))
      }
    }
    return v_digest
  }

  @WasmExport("benchmark")
  def benchmark(): Int = {
    var v_digest = 17
    locally {
      var v_clip = 0
      while ((v_clip < 69)) {
        var v_size = p_encode((250 + ((13 * v_clip) % 401)), ((7 * v_clip) % 21), v_clip)
        v_digest = p_meter(v_size, v_digest)
        v_clip += 1
      }
    }
    return v_digest
  }
}
