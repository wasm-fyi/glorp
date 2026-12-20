program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Maintains segment-tree minima and maxima for streaming sensor corrections and interval alarm queries.

  integer function benchmark() result(result_value)
    integer :: floor_tree(0:4095)
    integer :: ceil_tree(0:4095)
    integer :: digest, station, pos, value, lo, hi, operation, left, right, low, high
    digest = 17
    station = 0
    do while (station < 28)
      pos = 0
      do while (pos < 2048)
        value = mod((((pos * 113) + ((pos / 31) * 73)) + (station * 19)), 2048)
        floor_tree((pos + 2048)) = value
        ceil_tree((pos + 2048)) = value
        pos = (pos + 1)
      end do
      pos = 2047
      do while (pos > 0)
        lo = floor_tree((2 * pos))
        hi = ceil_tree((2 * pos))
        if (floor_tree(((2 * pos) + 1)) < lo) then
          lo = floor_tree(((2 * pos) + 1))
        end if
        if (ceil_tree(((2 * pos) + 1)) > hi) then
          hi = ceil_tree(((2 * pos) + 1))
        end if
        floor_tree(pos) = lo
        ceil_tree(pos) = hi
        pos = (pos - 1)
      end do
      operation = 0
      do while (operation < 4096)
        if (mod(operation, 3) == 0) then
          pos = (2048 + mod(((operation * 73) + (station * 19)), 2048))
          value = mod((((operation * 29) + (station * 131)) + ((operation / 13) * 337)), 2048)
          floor_tree(pos) = value
          ceil_tree(pos) = value
          pos = (pos / 2)
          do while (pos > 0)
            lo = floor_tree((2 * pos))
            hi = ceil_tree((2 * pos))
            if (floor_tree(((2 * pos) + 1)) < lo) then
              lo = floor_tree(((2 * pos) + 1))
            end if
            if (ceil_tree(((2 * pos) + 1)) > hi) then
              hi = ceil_tree(((2 * pos) + 1))
            end if
            floor_tree(pos) = lo
            ceil_tree(pos) = hi
            pos = (pos / 2)
          end do
        else
          left = mod((((operation * 79) + (station * 89)) + ((operation / 17) * 189)), 1976)
          right = ((left + 2) + mod(((operation * 13) + (station * 17)), 71))
          left = (left + 2048)
          right = (right + 2048)
          low = 2048
          high = 0
          do while (left < right)
            if (mod(left, 2) == 1) then
              if (floor_tree(left) < low) then
                low = floor_tree(left)
              end if
              if (ceil_tree(left) > high) then
                high = ceil_tree(left)
              end if
              left = (left + 1)
            end if
            if (mod(right, 2) == 1) then
              right = (right - 1)
              if (floor_tree(right) < low) then
                low = floor_tree(right)
              end if
              if (ceil_tree(right) > high) then
                high = ceil_tree(right)
              end if
            end if
            left = (left / 2)
            right = (right / 2)
          end do
          digest = mix(digest, high)
          digest = mix(digest, low)
        end if
        operation = (operation + 1)
      end do
      station = (station + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
