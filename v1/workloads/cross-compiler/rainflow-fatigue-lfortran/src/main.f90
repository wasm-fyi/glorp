program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Extracts reversals from noisy strain gauge traces and applies four-point rainflow fatigue counting.

  integer function benchmark() result(result_value)
    integer :: extrema(0:3071)
    integer :: cycle_histogram(0:143)
    integer :: digest, sensor, bucket, count, direction, prev, sample, phase, reading, following, reversal, more, left, middle, right, i, partial
    digest = 17
    sensor = 0
    do while (sensor < 32)
      bucket = 0
      do while (bucket < 144)
        cycle_histogram(bucket) = 0
        bucket = (bucket + 1)
      end do
      count = 0
      direction = 0
      prev = 0
      sample = 0
      do while (sample < 3072)
        phase = mod((sample * (3 + mod(sensor, 5))), 190)
        if (phase > 95) then
          phase = (190 - phase)
        end if
        reading = ((768 + (phase * (5 + mod((sample / 317), 5)))) + mod(((sample * 19) + (sensor * 71)), 143))
        following = 0
        if (reading > prev) then
          following = 1
        else if (reading < prev) then
          following = 2
        end if
        reversal = 0
        if (sample == 0) then
          reversal = 1
          following = 0
          prev = reading
        else if ((direction /= 0) .and. (following /= 0) .and. (direction /= following)) then
          reversal = 1
        end if
        if (reversal > 0) then
          extrema(count) = prev
          count = (count + 1)
          more = 1
          do while ((count >= 4) .and. (more > 0))
            left = (extrema((count - 3)) - extrema((count - 4)))
            middle = (extrema((count - 2)) - extrema((count - 3)))
            right = (extrema((count - 1)) - extrema((count - 2)))
            if (left < 0) then
              left = (0 - left)
            end if
            if (middle < 0) then
              middle = (0 - middle)
            end if
            if (right < 0) then
              right = (0 - right)
            end if
            if ((middle <= left) .and. (middle <= right)) then
              bucket = (middle / 8)
              cycle_histogram(bucket) = (cycle_histogram(bucket) + 2)
              extrema((count - 3)) = extrema((count - 1))
              count = (count - 2)
            else
              more = 0
            end if
          end do
        end if
        if (following > 0) then
          direction = following
        end if
        prev = reading
        sample = (sample + 1)
      end do
      if (prev /= extrema((count - 1))) then
        extrema(count) = prev
        count = (count + 1)
      end if
      i = 1
      do while (i < count)
        partial = (extrema(i) - extrema((i - 1)))
        if (partial < 0) then
          partial = (0 - partial)
        end if
        bucket = (partial / 8)
        cycle_histogram(bucket) = (cycle_histogram(bucket) + 1)
        i = (i + 1)
      end do
      bucket = 0
      do while (bucket < 144)
        digest = mix(digest, cycle_histogram(bucket))
        bucket = (bucket + 1)
      end do
      sensor = (sensor + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
