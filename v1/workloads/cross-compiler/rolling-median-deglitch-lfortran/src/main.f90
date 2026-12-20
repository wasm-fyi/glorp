program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Repairs short sensor impulses using two-level rolling histograms and median-centered deviation thresholds.

  integer function benchmark() result(result_value)
    integer :: window(0:127)
    integer :: histogram(0:255)
    integer :: buckets(0:15)
    integer :: digest, channel, value, group, sample, corrected, center, reading, cursor, count, dropped, rank, median, diff
    digest = 17
    channel = 0
    do while (channel < 28)
      value = 0
      do while (value < 256)
        histogram(value) = 0
        value = (value + 1)
      end do
      group = 0
      do while (group < 16)
        buckets(group) = 0
        group = (group + 1)
      end do
      sample = 0
      corrected = 0
      do while (sample < 4096)
        center = (80 + mod((((sample / 17) * 19) + (channel * 17)), 95))
        reading = ((center + mod(((sample * 97) + (channel * 73)), 37)) - 18)
        if (mod((((sample * 53) + (channel * 47)) + ((sample / 13) * 19)), 83) < 6) then
          reading = mod(((sample * 97) + (channel * 19)), 256)
        end if
        cursor = mod(sample, 128)
        count = (sample + 1)
        if (sample >= 128) then
          dropped = window(cursor)
          histogram(dropped) = (histogram(dropped) - 1)
          group = (dropped / 16)
          buckets(group) = (buckets(group) - 1)
          count = 128
        end if
        window(cursor) = reading
        histogram(reading) = (histogram(reading) + 1)
        group = (reading / 16)
        buckets(group) = (buckets(group) + 1)
        rank = ((count + 1) / 2)
        group = 0
        do while (rank > buckets(group))
          rank = (rank - buckets(group))
          group = (group + 1)
        end do
        median = (16 * group)
        do while (rank > histogram(median))
          rank = (rank - histogram(median))
          median = (median + 1)
        end do
        diff = (reading - median)
        if (diff < 0) then
          diff = (0 - diff)
        end if
        if (diff > (43 + mod(channel, 11))) then
          corrected = (corrected + 1)
          reading = median
        end if
        digest = mix(digest, reading)
        sample = (sample + 1)
      end do
      digest = mix(digest, corrected)
      channel = (channel + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
