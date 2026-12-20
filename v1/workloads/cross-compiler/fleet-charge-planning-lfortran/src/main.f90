program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Plans minimum-cost fleet charging with next-cheaper station indexes and a hard battery capacity.

  integer function benchmark() result(result_value)
    integer :: energy(0:191)
    integer :: price(0:192)
    integer :: cheaper(0:192)
    integer :: station_stack(0:192)
    integer :: digest, route, i, capacity, used, dropping, ahead, stored, expense, desired, j
    digest = 17
    route = 0
    do while (route < 32)
      i = 0
      capacity = (30 + mod(route, 11))
      do while (i < 192)
        energy(i) = (2 + mod((((i * 17) + (route * 11)) + ((i / 9) * 23)), 13))
        price(i) = (3 + mod((((i * 31) + (route * 23)) + ((i / 11) * 17)), 113))
        i = (i + 1)
      end do
      price(192) = 0
      station_stack(0) = 192
      used = 1
      i = 192
      do while (i > 0)
        i = (i - 1)
        dropping = 1
        do while ((used > 0) .and. (dropping > 0))
          ahead = station_stack((used - 1))
          if (price(ahead) >= price(i)) then
            used = (used - 1)
          else
            dropping = 0
          end if
        end do
        cheaper(i) = station_stack((used - 1))
        station_stack(used) = i
        used = (used + 1)
      end do
      stored = 0
      expense = 0
      i = 0
      do while (i < 192)
        desired = 0
        j = i
        do while ((j < cheaper(i)) .and. (desired < capacity))
          desired = (desired + energy(j))
          j = (j + 1)
        end do
        if (desired > capacity) then
          desired = capacity
        end if
        if (desired > stored) then
          expense = (expense + ((desired - stored) * price(i)))
          stored = desired
        end if
        stored = (stored - energy(i))
        i = (i + 1)
      end do
      digest = mix(digest, expense)
      route = (route + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
