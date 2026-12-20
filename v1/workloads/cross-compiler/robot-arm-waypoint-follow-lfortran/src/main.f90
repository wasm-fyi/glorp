program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Tracks planar waypoints with a three-link arm using discrete coordinate descent and joint-motion costs.

  integer function arm_sine(angle) result(result_value)
    integer :: angle
    integer :: q, sign, y
    q = mod((angle + 72), 24)
    sign = 1
    if (q >= 12) then
      q = (q - 12)
      sign = (-1)
    end if
    if (q > 6) then
      q = (12 - q)
    end if
    y = 0
    if (q == 1) then
      y = 265
    else if (q == 2) then
      y = 512
    else if (q == 3) then
      y = 724
    else if (q == 4) then
      y = 887
    else if (q == 5) then
      y = 989
    else if (q == 6) then
      y = 1024
    end if
    result_value = (sign * y)
    return
  end function arm_sine

  integer function arm_error(first, second, last, x, y) result(result_value)
    integer :: first, second, last, x, y
    integer :: a1, a2, a3, dx, dy
    a1 = first
    a2 = (first + second)
    a3 = ((first + second) + last)
    dx = (((((arm_sine((a1 + 6)) * 83) + (arm_sine((a2 + 6)) * 61)) + (arm_sine((a3 + 6)) * 43)) / 1024) - x)
    dy = (((((arm_sine(a1) * 83) + (arm_sine(a2) * 61)) + (arm_sine(a3) * 43)) / 1024) - y)
    result_value = ((dx * dx) + (dy * dy))
    return
  end function arm_error

  integer function benchmark() result(result_value)
    integer :: digest, cell, a, b, c, waypoint, x, y, error_value, trial, candidate, winner, best, direction, aa, bb, cc, score, adjustment
    digest = 17
    cell = 0
    do while (cell < 34)
      a = 0
      b = 0
      c = 0
      waypoint = 0
      do while (waypoint < 160)
        x = (mod((((waypoint * 71) + ((waypoint / 17) * 19)) + (cell * 83)), 273) - 136)
        y = (mod((((waypoint * 119) + ((waypoint / 11) * 31)) + (cell * 53)), 273) - 136)
        error_value = arm_error(a, b, c, x, y)
        trial = 0
        do while (trial < 9)
          candidate = 0
          winner = 0
          best = error_value
          do while (candidate < 6)
            direction = 1
            if (mod(candidate, 2) == 0) then
              direction = (-1)
            end if
            aa = a
            bb = b
            cc = c
            if (candidate < 2) then
              aa = (a + direction)
            else if (candidate < 4) then
              bb = (b + direction)
            else
              cc = (c + direction)
            end if
            score = (arm_error(aa, bb, cc, x, y) + 1)
            if (score < best) then
              best = score
              winner = (candidate + 1)
            end if
            candidate = (candidate + 1)
          end do
          if (winner > 0) then
            adjustment = 1
            if (mod(winner, 2) == 1) then
              adjustment = (-1)
            end if
            if (winner <= 2) then
              a = mod(((a + 24) + adjustment), 24)
            else if (winner <= 4) then
              b = mod(((b + 24) + adjustment), 24)
            else
              c = mod(((c + 24) + adjustment), 24)
            end if
            error_value = (best - 1)
          else
            trial = 9
          end if
          trial = (trial + 1)
        end do
        digest = mix(digest, (((a * 576) + (b * 24)) + c))
        digest = mix(digest, error_value)
        waypoint = (waypoint + 1)
      end do
      cell = (cell + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
