program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Decodes multiplexed instrument channels and ranks dominant Walsh coefficients over synchronized sample blocks.

  integer function benchmark() result(result_value)
    integer :: sample_block(0:255)
    integer :: power(0:255)
    integer :: digest, instrument, bin, frame, sample, carriers, lane, speaker, code_sign, address, stride, group, item, left, right, a, b, coefficient, place, best
    digest = 17
    instrument = 0
    do while (instrument < 32)
      bin = 0
      do while (bin < 256)
        power(bin) = 0
        bin = (bin + 1)
      end do
      frame = 0
      do while (frame < 24)
        sample = 0
        do while (sample < 256)
          carriers = 0
          lane = 1
          do while (lane <= 8)
            speaker = mod((((instrument * 37) + (frame * 11)) + (lane * 53)), 256)
            code_sign = 1
            address = sample
            do while ((address > 0) .and. (speaker > 0))
              if ((mod(address, 2) == 1) .and. (mod(speaker, 2) == 1)) then
                code_sign = (0 - code_sign)
              end if
              address = (address / 2)
              speaker = (speaker / 2)
            end do
            carriers = (carriers + (code_sign * ((13 + (lane * lane)) + mod(frame, 7))))
            lane = (lane + 1)
          end do
          sample_block(sample) = ((carriers + mod((((sample * 31) + (instrument * 13)) + (frame * 17)), 61)) - 30)
          sample = (sample + 1)
        end do
        stride = 1
        do while (stride < 256)
          group = 0
          do while (group < 256)
            item = 0
            do while (item < stride)
              left = (group + item)
              right = (left + stride)
              a = sample_block(left)
              b = sample_block(right)
              sample_block(left) = (a + b)
              sample_block(right) = (a - b)
              item = (item + 1)
            end do
            group = (group + (stride * 2))
          end do
          stride = (stride * 2)
        end do
        bin = 0
        do while (bin < 256)
          coefficient = sample_block(bin)
          if (coefficient < 0) then
            coefficient = (0 - coefficient)
          end if
          power(bin) = (power(bin) + coefficient)
          bin = (bin + 1)
        end do
        frame = (frame + 1)
      end do
      place = 0
      do while (place < 12)
        best = 0
        bin = 1
        do while (bin < 256)
          if (power(bin) > power(best)) then
            best = bin
          end if
          bin = (bin + 1)
        end do
        digest = mix(digest, best)
        digest = mix(digest, power(best))
        power(best) = 0
        place = (place + 1)
      end do
      instrument = (instrument + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
