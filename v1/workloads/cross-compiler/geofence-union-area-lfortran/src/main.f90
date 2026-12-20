program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Sweeps geofence rectangles to compute union area and boundary length over a raster coordinate domain.

  integer function benchmark() result(result_value)
    integer :: change_head(0:256)
    integer :: event_next(0:1024)
    integer :: event_lower(0:1024)
    integer :: event_upper(0:1024)
    integer :: coverage_units(0:191)
    integer :: previous_mask(0:191)
    integer :: digest, zone, x, y, item, left, lower, right, upper, opening, closing, area, perimeter, event_id, direction, below, state
    digest = 17
    zone = 0
    do while (zone < 30)
      x = 0
      do while (x <= 256)
        change_head(x) = 0
        x = (x + 1)
      end do
      y = 0
      do while (y < 192)
        coverage_units(y) = 0
        previous_mask(y) = 0
        y = (y + 1)
      end do
      item = 0
      do while (item < 512)
        left = mod((((item * 73) + ((item / 17) * 47)) + (zone * 37)), 256)
        lower = mod((((item * 31) + ((item / 19) * 13)) + (zone * 71)), 192)
        right = ((left + 1) + mod(((item * 19) + (zone * 17)), 27))
        upper = ((lower + 1) + mod(((item * 83) + (zone * 41)), 19))
        if (right > 256) then
          right = 256
        end if
        if (upper > 192) then
          upper = 192
        end if
        opening = ((item * 2) + 1)
        closing = (opening + 1)
        event_next(opening) = change_head(left)
        event_lower(opening) = lower
        event_upper(opening) = upper
        change_head(left) = opening
        event_next(closing) = change_head(right)
        event_lower(closing) = lower
        event_upper(closing) = upper
        change_head(right) = closing
        item = (item + 1)
      end do
      area = 0
      perimeter = 0
      x = 0
      do while (x <= 256)
        event_id = change_head(x)
        do while (event_id > 0)
          y = event_lower(event_id)
          upper = event_upper(event_id)
          direction = 1
          if (mod(event_id, 2) == 0) then
            direction = (-1)
          end if
          do while (y < upper)
            coverage_units(y) = (coverage_units(y) + direction)
            y = (y + 1)
          end do
          event_id = event_next(event_id)
        end do
        y = 0
        below = 0
        do while (y < 192)
          state = 0
          if (coverage_units(y) > 0) then
            state = 1
          end if
          if (state /= below) then
            perimeter = (perimeter + 1)
          end if
          if (state /= previous_mask(y)) then
            perimeter = (perimeter + 1)
          end if
          previous_mask(y) = state
          below = state
          area = (area + state)
          y = (y + 1)
        end do
        perimeter = (perimeter + below)
        x = (x + 1)
      end do
      digest = mix(digest, area)
      digest = mix(digest, perimeter)
      zone = (zone + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
