program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Joins observations across timestamp streams with a sliding keyed window and independent value sums.

  integer function benchmark() result(result_value)
    integer :: timestamps(0:3071)
    integer :: codes(0:3071)
    integer :: amounts(0:3071)
    integer :: active(0:95)
    integer :: total_value(0:95)
    integer :: digest, scenario, key, sensor_time, item, lower, upper, query_time, query_id, until, after, adding, removing
    digest = 17
    scenario = 0
    do while (scenario < 35)
      key = 0
      do while (key < 96)
        active(key) = 0
        total_value(key) = 0
        key = (key + 1)
      end do
      sensor_time = 0
      item = 0
      do while (item < 3072)
        sensor_time = (sensor_time + mod((((item * 17) + (scenario * 23)) + ((item / 19) * 31)), 9))
        timestamps(item) = sensor_time
        codes(item) = mod((((item * 119) + (scenario * 61)) + ((item / 13) * 31)), 96)
        amounts(item) = (2 + mod(((item * 97) + (scenario * 23)), 193))
        item = (item + 1)
      end do
      lower = 0
      upper = 0
      query_time = 0
      query_id = 0
      do while (query_id < 2048)
        query_time = (query_time + mod((((query_id * 29) + (scenario * 47)) + ((query_id / 17) * 13)), 13))
        until = (query_time + 15)
        after = (query_time - 35)
        adding = 1
        do while ((upper < 3072) .and. (adding > 0))
          if (timestamps(upper) <= until) then
            key = codes(upper)
            active(key) = (active(key) + 1)
            total_value(key) = (total_value(key) + amounts(upper))
            upper = (upper + 1)
          else
            adding = 0
          end if
        end do
        removing = 1
        do while ((lower < upper) .and. (removing > 0))
          if (timestamps(lower) < after) then
            key = codes(lower)
            active(key) = (active(key) - 1)
            total_value(key) = (total_value(key) - amounts(lower))
            lower = (lower + 1)
          else
            removing = 0
          end if
        end do
        key = mod((((query_id * 71) + ((query_id / 9) * 41)) + (scenario * 131)), 96)
        digest = mix(digest, active(key))
        digest = mix(digest, total_value(key))
        query_id = (query_id + 1)
      end do
      scenario = (scenario + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
