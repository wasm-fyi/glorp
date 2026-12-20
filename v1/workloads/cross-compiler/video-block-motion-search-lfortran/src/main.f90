program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Searches displaced block candidates with a sum-of-absolute-differences cost and motion tie-breaking.

  integer function benchmark() result(result_value)
    integer :: first_frame(0:3071)
    integer :: second_frame(0:3071)
    integer :: digest, pair_id, sample, y, x, sx, sy, vertical, winner, mv, horizontal, fx, fy, error_value, j, i, diff, dx, dy
    digest = 17
    pair_id = 0
    do while (pair_id < 18)
      sample = 0
      do while (sample < 3072)
        y = (sample / 64)
        x = mod(sample, 64)
        first_frame(sample) = mod(((((x * 97) + (y * 131)) + (((x / 9) * (y / 7)) * 43)) + (pair_id * 19)), 256)
        sample = (sample + 1)
      end do
      sample = 0
      do while (sample < 3072)
        y = (sample / 64)
        x = mod(sample, 64)
        sx = mod(((((x + 64) + ((x / 21) * 2)) - mod(pair_id, 5)) - 1), 64)
        sy = mod(((((y + 48) + ((y / 17) * 3)) - mod(pair_id, 7)) - 1), 48)
        second_frame(sample) = mod((first_frame(((sy * 64) + sx)) + mod(((sample * 17) + (pair_id * 19)), 7)), 256)
        sample = (sample + 1)
      end do
      y = 4
      do while (y < 36)
        x = 4
        do while (x < 52)
          vertical = 0
          winner = 100000
          mv = 0
          do while (vertical < 9)
            horizontal = 0
            do while (horizontal < 9)
              fx = ((x + horizontal) - 4)
              fy = ((y + vertical) - 4)
              error_value = 0
              j = 0
              do while (j < 8)
                i = 0
                do while (i < 8)
                  diff = (first_frame(((((fy + j) * 64) + fx) + i)) - second_frame(((((y + j) * 64) + x) + i)))
                  if (diff < 0) then
                    diff = (0 - diff)
                  end if
                  error_value = (error_value + diff)
                  i = (i + 1)
                end do
                j = (j + 1)
              end do
              dx = (horizontal - 4)
              dy = (vertical - 4)
              error_value = (((error_value * 17) + (dx * dx)) + (dy * dy))
              if (error_value < winner) then
                winner = error_value
                mv = ((9 * vertical) + horizontal)
              end if
              horizontal = (horizontal + 1)
            end do
            vertical = (vertical + 1)
          end do
          digest = mix(digest, mv)
          digest = mix(digest, winner)
          x = (x + 8)
        end do
        y = (y + 8)
      end do
      pair_id = (pair_id + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
