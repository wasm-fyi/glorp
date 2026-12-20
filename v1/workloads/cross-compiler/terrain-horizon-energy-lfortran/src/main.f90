program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Computes directional terrain shadows and direct solar exposure from integer horizon envelopes.

  integer function benchmark() result(result_value)
    integer :: ground(0:3071)
    integer :: exposed(0:3071)
    integer :: digest, latitude, pos, x, y, direction, slope, lines, steps, line_id, step_id, skyline, projection
    digest = 17
    latitude = 0
    do while (latitude < 24)
      pos = 0
      do while (pos < 3072)
        x = mod(pos, 64)
        y = (pos / 64)
        ground(pos) = ((45 + mod(((((x / 5) * (y / 7)) * 19) + (latitude * 53)), 173)) + mod((((x * 31) + (y * 13)) + (latitude * 37)), 57))
        exposed(pos) = 0
        pos = (pos + 1)
      end do
      direction = 0
      do while (direction < 4)
        slope = (3 + mod(((direction * 13) + (latitude * 19)), 27))
        lines = 48
        steps = 64
        if (direction > 1) then
          lines = 64
          steps = 48
        end if
        line_id = 0
        do while (line_id < lines)
          step_id = 0
          skyline = 0
          do while (step_id < steps)
            pos = ((line_id * 64) + step_id)
            if (direction == 1) then
              pos = (((line_id * 64) + 63) - step_id)
            else if (direction == 2) then
              pos = ((64 * step_id) + line_id)
            else if (direction == 3) then
              pos = ((64 * (47 - step_id)) + line_id)
            end if
            projection = ((ground(pos) * 16) + (slope * step_id))
            if (projection >= skyline) then
              exposed(pos) = ((exposed(pos) + 20) + slope)
              skyline = projection
            end if
            step_id = (step_id + 1)
          end do
          line_id = (line_id + 1)
        end do
        direction = (direction + 1)
      end do
      pos = 0
      do while (pos < 3072)
        digest = mix(digest, exposed(pos))
        pos = (pos + 1)
      end do
      latitude = (latitude + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
