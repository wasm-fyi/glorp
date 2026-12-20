program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Removes speckle and bridges small gaps in binary coverage masks with alternating cross stencils.

  integer function benchmark() result(result_value)
    integer :: coverage_mask(0:4095)
    integer :: pending_mask(0:4095)
    integer :: digest, frame, pixel, x, y, footprint, assigned, phase, count, runs, prev, pixels, value
    digest = 17
    frame = 0
    do while (frame < 25)
      pixel = 0
      do while (pixel < 4096)
        x = mod(pixel, 64)
        y = (pixel / 64)
        footprint = mod((((((x / 9) * (y / 7)) + (frame * (y / 11))) + (x * 3)) + (y * 5)), 47)
        assigned = 0
        if ((footprint < 18) .or. ((mod(((x + y) + frame), 16) < 10) .and. (mod(((x + (3 * y)) + frame), 37) < 25))) then
          assigned = 1
        end if
        if (mod((((x * 13) + (y * 19)) + (frame * 17)), 61) < 4) then
          assigned = (1 - assigned)
        end if
        coverage_mask(pixel) = assigned
        pixel = (pixel + 1)
      end do
      phase = 0
      do while (phase < 4)
        pixel = 0
        do while (pixel < 4096)
          count = coverage_mask(pixel)
          if (mod(pixel, 64) > 0) then
            count = (count + coverage_mask((pixel - 1)))
          end if
          if (mod(pixel, 64) < 63) then
            count = (count + coverage_mask((pixel + 1)))
          end if
          if (pixel >= 64) then
            count = (count + coverage_mask((pixel - 64)))
          end if
          if (pixel < 4032) then
            count = (count + coverage_mask((pixel + 64)))
          end if
          assigned = 0
          if ((phase == 0) .or. (phase == 3)) then
            if (count == 5) then
              assigned = 1
            end if
          else
            if (count > 0) then
              assigned = 1
            end if
          end if
          pending_mask(pixel) = assigned
          pixel = (pixel + 1)
        end do
        pixel = 0
        do while (pixel < 4096)
          coverage_mask(pixel) = pending_mask(pixel)
          pixel = (pixel + 1)
        end do
        phase = (phase + 1)
      end do
      y = 0
      do while (y < 64)
        x = 0
        runs = 0
        prev = 0
        pixels = 0
        do while (x < 64)
          value = coverage_mask(((y * 64) + x))
          if (value > prev) then
            runs = (runs + 1)
          end if
          pixels = (pixels + value)
          prev = value
          x = (x + 1)
        end do
        digest = mix(digest, ((65 * runs) + pixels))
        y = (y + 1)
      end do
      frame = (frame + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
