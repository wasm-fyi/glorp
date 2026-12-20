program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Extracts an industrial floor obstruction skyline using linked interval events and a bounded height multiset.

  integer function benchmark() result(result_value)
    integer :: head_at(0:512)
    integer :: next_event(0:1536)
    integer :: height_of(0:1536)
    integer :: population(0:256)
    integer :: digest, facility, x, elevation, item, left, right, open_edge, close_edge, peak, previous, filled_area, event_id
    digest = 17
    facility = 0
    do while (facility < 30)
      x = 0
      do while (x <= 512)
        head_at(x) = 0
        x = (x + 1)
      end do
      elevation = 0
      do while (elevation <= 256)
        population(elevation) = 0
        elevation = (elevation + 1)
      end do
      item = 0
      do while (item < 768)
        left = mod((((item * 131) + ((item / 29) * 17)) + (facility * 67)), 512)
        right = ((left + 2) + mod(((item * 17) + (facility * 23)), 57))
        if (right > 512) then
          right = 512
        end if
        elevation = (1 + mod((((item * 31) + ((item / 17) * 7)) + (facility * 43)), 256))
        open_edge = ((item * 2) + 1)
        close_edge = (open_edge + 1)
        next_event(open_edge) = head_at(left)
        height_of(open_edge) = elevation
        head_at(left) = open_edge
        next_event(close_edge) = head_at(right)
        height_of(close_edge) = elevation
        head_at(right) = close_edge
        item = (item + 1)
      end do
      x = 0
      peak = 0
      previous = 0
      filled_area = 0
      do while (x <= 512)
        event_id = head_at(x)
        do while (event_id > 0)
          elevation = height_of(event_id)
          if (mod(event_id, 2) == 1) then
            population(elevation) = (population(elevation) + 1)
            if (elevation > peak) then
              peak = elevation
            end if
          else
            population(elevation) = (population(elevation) - 1)
          end if
          event_id = next_event(event_id)
        end do
        do while ((peak > 0) .and. (population(peak) == 0))
          peak = (peak - 1)
        end do
        if (peak /= previous) then
          digest = mix(digest, x)
          digest = mix(digest, peak)
          previous = peak
        end if
        filled_area = (filled_area + peak)
        x = (x + 1)
      end do
      digest = mix(digest, filled_area)
      facility = (facility + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
