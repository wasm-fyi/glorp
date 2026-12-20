program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Simplifies dense survey tracks by recursive splitting with an L1-scaled point-to-line error bound.

  integer function benchmark() result(result_value)
    integer :: coordinates_y(0:511)
    integer :: selected(0:511)
    integer :: stack_left(0:511)
    integer :: stack_right(0:511)
    integer :: digest, survey, point, phase, depth, tolerance, left, right, dy, dx, scale, furthest, error_value, vertical, cross
    digest = 17
    survey = 0
    do while (survey < 42)
      point = 0
      do while (point < 512)
        phase = mod((point * (3 + mod(survey, 5))), 190)
        if (phase >= 95) then
          phase = (190 - phase)
        end if
        coordinates_y(point) = ((phase * (2 + mod((point / 113), 3))) + mod(((point * 19) + (survey * 23)), 27))
        selected(point) = 0
        point = (point + 1)
      end do
      selected(0) = 1
      selected(511) = 1
      stack_left(0) = 0
      stack_right(0) = 511
      depth = 1
      tolerance = (4 + mod(survey, 14))
      do while (depth > 0)
        depth = (depth - 1)
        left = stack_left(depth)
        right = stack_right(depth)
        dy = (coordinates_y(right) - coordinates_y(left))
        dx = (right - left)
        scale = (dx + dy)
        if (dy < 0) then
          scale = (dx - dy)
        end if
        furthest = 0
        error_value = (scale * tolerance)
        point = (left + 1)
        do while (point < right)
          vertical = (coordinates_y(point) - coordinates_y(left))
          cross = ((vertical * dx) - ((point - left) * dy))
          if (cross < 0) then
            cross = (0 - cross)
          end if
          if (cross > error_value) then
            error_value = cross
            furthest = point
          end if
          point = (point + 1)
        end do
        if (furthest > 0) then
          selected(furthest) = 1
          stack_left(depth) = left
          stack_right(depth) = furthest
          stack_left((depth + 1)) = furthest
          stack_right((depth + 1)) = right
          depth = (depth + 2)
        end if
      end do
      point = 0
      do while (point < 512)
        if (selected(point) == 1) then
          digest = mix(digest, point)
          digest = mix(digest, coordinates_y(point))
        end if
        point = (point + 1)
      end do
      survey = (survey + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
