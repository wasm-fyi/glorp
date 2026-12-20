program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Estimates camera translation from sparse feature correspondences with bounded-consensus scoring and a robust refinement.

  integer function benchmark() result(result_value)
    integer :: delta_x(0:287)
    integer :: delta_y(0:287)
    integer :: digest, frame, original_x, original_y, i, nx, ny, trial, inlier_best, cost_best, pick_x, pick_y, candidate, x, y, count, cost, dx, dy, error_value, sum_x, sum_y, center_x, center_y
    digest = 17
    frame = 0
    do while (frame < 34)
      original_x = (mod(((frame * 17) + 41), 73) - 36)
      original_y = (mod(((frame * 19) + 71), 85) - 42)
      i = 0
      do while (i < 288)
        nx = (mod((((i * 37) + (frame * 31)) + ((i / 17) * 19)), 11) - 5)
        ny = (mod((((i * 47) + (frame * 43)) + ((i / 19) * 31)), 13) - 6)
        if (mod(((i * 71) + (frame * 13)), 97) < 27) then
          nx = (mod(((i * 71) + (frame * 13)), 119) - 59)
          ny = (mod(((i * 37) + (frame * 73)), 139) - 69)
        end if
        delta_x(i) = (original_x + nx)
        delta_y(i) = (original_y + ny)
        i = (i + 1)
      end do
      trial = 0
      inlier_best = 0
      cost_best = 10000000
      pick_x = 0
      pick_y = 0
      do while (trial < 80)
        candidate = mod(((trial * 71) + (frame * 31)), 288)
        x = delta_x(candidate)
        y = delta_y(candidate)
        count = 0
        cost = 0
        i = 0
        do while (i < 288)
          dx = (delta_x(i) - x)
          dy = (delta_y(i) - y)
          error_value = ((dx * dx) + (dy * dy))
          if (error_value <= 113) then
            count = (count + 1)
            cost = (cost + error_value)
          end if
          i = (i + 1)
        end do
        if ((count > inlier_best) .or. ((count == inlier_best) .and. (cost < cost_best))) then
          inlier_best = count
          cost_best = cost
          pick_x = x
          pick_y = y
        end if
        trial = (trial + 1)
      end do
      sum_x = 0
      sum_y = 0
      i = 0
      do while (i < 288)
        x = delta_x(i)
        y = delta_y(i)
        dx = (x - pick_x)
        dy = (y - pick_y)
        if (((dx * dx) + (dy * dy)) <= 113) then
          sum_x = (sum_x + x)
          sum_y = (sum_y + y)
        end if
        i = (i + 1)
      end do
      center_x = (sum_x / inlier_best)
      center_y = (sum_y / inlier_best)
      digest = mix(digest, (center_x + 1024))
      digest = mix(digest, (center_y + 1024))
      digest = mix(digest, inlier_best)
      digest = mix(digest, cost_best)
      frame = (frame + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
