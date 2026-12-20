program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Applies serpentine quantization and diffuses neighboring pigment errors across coarse scanned graphics.

  integer function benchmark() result(result_value)
    integer :: current_error(0:99)
    integer :: next_error(0:99)
    integer :: digest, plate, pad, row, x, direction, density, col, target, corrected, dot_level, error_value
    digest = 17
    plate = 0
    do while (plate < 16)
      pad = 0
      do while (pad < 100)
        current_error(pad) = 0
        pad = (pad + 1)
      end do
      row = 0
      do while (row < 86)
        pad = 0
        do while (pad < 100)
          next_error(pad) = 0
          pad = (pad + 1)
        end do
        x = 0
        direction = 1
        if (mod(row, 2) == 1) then
          direction = (-1)
        end if
        density = 0
        do while (x < 96)
          col = (x + 2)
          if (direction < 0) then
            col = (97 - x)
          end if
          target = (172 + mod(((((103 * col) + (131 * row)) + (97 * plate)) + (col * row)), 682))
          corrected = (target + (current_error(col) / 16))
          dot_level = 0
          if (corrected > 500) then
            dot_level = 1000
            density = ((density + 1) + mod(col, 7))
          end if
          error_value = (corrected - dot_level)
          current_error((col + direction)) = (current_error((col + direction)) + (7 * error_value))
          next_error((col - direction)) = (next_error((col - direction)) + (3 * error_value))
          next_error(col) = (next_error(col) + (5 * error_value))
          next_error((col + direction)) = (next_error((col + direction)) + error_value)
          x = (x + 1)
        end do
        pad = 0
        do while (pad < 100)
          current_error(pad) = next_error(pad)
          pad = (pad + 1)
        end do
        digest = mix(digest, density)
        row = (row + 1)
      end do
      plate = (plate + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
