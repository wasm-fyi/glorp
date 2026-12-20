program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Runs a quantized vision layer with grouped convolution, bias, activation and spatial max pooling.

  integer function benchmark() result(result_value)
    integer :: pixels(0:1727)
    integer :: weights(0:161)
    integer :: features(0:2903)
    integer :: digest, image_id, pos, channel, x, y, output_channel, sum, index, source_pos, filter_pos, p, value
    digest = 17
    image_id = 0
    do while (image_id < 24)
      pos = 0
      do while (pos < 1728)
        channel = mod(pos, 3)
        x = mod((pos / 3), 24)
        y = (pos / 72)
        pixels(pos) = (mod((((((x * 71) + (y * 43)) + (((x / 7) * (y / 5)) * 11)) + (image_id * 37)) + (channel * 53)), 127) - 63)
        pos = (pos + 1)
      end do
      pos = 0
      do while (pos < 162)
        weights(pos) = (mod((((pos * 19) + (image_id * 3)) + ((pos / 17) * 7)), 17) - 8)
        pos = (pos + 1)
      end do
      y = 0
      do while (y < 22)
        x = 0
        do while (x < 22)
          output_channel = 0
          do while (output_channel < 6)
            sum = (mod(((output_channel * 71) + (image_id * 31)), 256) - 128)
            channel = 0
            do while (channel < 3)
              if (mod(channel, 2) == mod(output_channel, 2)) then
                index = 0
                do while (index < 9)
                  source_pos = ((((y + (index / 3)) * 72) + ((x + mod(index, 3)) * 3)) + channel)
                  filter_pos = (((output_channel * 27) + (channel * 9)) + index)
                  sum = (sum + (pixels(source_pos) * weights(filter_pos)))
                  index = (index + 1)
                end do
              end if
              channel = (channel + 1)
            end do
            sum = (sum / 16)
            if (sum < 0) then
              sum = 0
            end if
            if (sum > 255) then
              sum = 255
            end if
            features(((((y * 22) + x) * 6) + output_channel)) = sum
            output_channel = (output_channel + 1)
          end do
          x = (x + 1)
        end do
        y = (y + 1)
      end do
      y = 0
      do while (y < 22)
        x = 0
        do while (x < 22)
          channel = 0
          do while (channel < 6)
            p = ((((y * 22) + x) * 6) + channel)
            value = features(p)
            if (features((p + 6)) > value) then
              value = features((p + 6))
            end if
            if (features((p + 132)) > value) then
              value = features((p + 132))
            end if
            if (features((p + 138)) > value) then
              value = features((p + 138))
            end if
            digest = mix(digest, value)
            channel = (channel + 1)
          end do
          x = (x + 2)
        end do
        y = (y + 2)
      end do
      image_id = (image_id + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
