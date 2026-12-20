program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Builds warehouse picking tours using nearest-neighbor seeding and bounded first-improvement two-opt.

  integer function benchmark() result(result_value)
    integer :: coordinates_x(0:87)
    integer :: coordinates_y(0:87)
    integer :: distance_map(0:7743)
    integer :: order_ids(0:87)
    integer :: picked(0:87)
    integer :: digest, wave, item, other, dx, dy, current, pos, selected, best, distance, iteration, improving, left, a, b, right, c, d, old_cost, new_cost, lo, hi, swap, total
    digest = 17
    wave = 0
    do while (wave < 18)
      item = 0
      do while (item < 88)
        coordinates_x(item) = mod((((item * 31) + ((item / 9) * 71)) + (wave * 17)), 171)
        coordinates_y(item) = mod((((item * 19) + ((item / 11) * 97)) + (wave * 31)), 147)
        picked(item) = 0
        item = (item + 1)
      end do
      item = 0
      do while (item < 88)
        other = 0
        do while (other < 88)
          dx = (coordinates_x(item) - coordinates_x(other))
          dy = (coordinates_y(item) - coordinates_y(other))
          if (dx < 0) then
            dx = (0 - dx)
          end if
          if (dy < 0) then
            dy = (0 - dy)
          end if
          distance_map(((item * 88) + other)) = (dx + dy)
          other = (other + 1)
        end do
        item = (item + 1)
      end do
      current = 0
      order_ids(0) = current
      picked(current) = 1
      pos = 1
      do while (pos < 88)
        selected = 0
        best = 1000
        item = 0
        do while (item < 88)
          distance = distance_map(((current * 88) + item))
          if ((picked(item) == 0) .and. (distance < best)) then
            selected = item
            best = distance
          end if
          item = (item + 1)
        end do
        order_ids(pos) = selected
        picked(selected) = 1
        current = selected
        pos = (pos + 1)
      end do
      iteration = 0
      improving = 1
      do while ((iteration < 64) .and. (improving > 0))
        improving = 0
        left = 0
        do while ((left < 86) .and. (improving == 0))
          a = order_ids(left)
          b = order_ids((left + 1))
          right = (left + 2)
          do while ((right < 88) .and. (improving == 0))
            c = order_ids(right)
            d = order_ids(mod((right + 1), 88))
            old_cost = (distance_map(((a * 88) + b)) + distance_map(((c * 88) + d)))
            new_cost = (distance_map(((a * 88) + c)) + distance_map(((b * 88) + d)))
            if (new_cost < old_cost) then
              lo = (left + 1)
              hi = right
              do while (lo < hi)
                swap = order_ids(lo)
                order_ids(lo) = order_ids(hi)
                order_ids(hi) = swap
                lo = (lo + 1)
                hi = (hi - 1)
              end do
              improving = 1
            end if
            right = (right + 1)
          end do
          left = (left + 1)
        end do
        iteration = (iteration + 1)
      end do
      pos = 0
      total = 0
      do while (pos < 88)
        a = order_ids(pos)
        b = order_ids(mod((pos + 1), 88))
        total = (total + distance_map(((a * 88) + b)))
        digest = mix(digest, a)
        pos = (pos + 1)
      end do
      digest = mix(digest, total)
      wave = (wave + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
