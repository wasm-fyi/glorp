program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Binarizes unevenly illuminated document scans using integral sums, local variances and row run lengths.

  integer function benchmark() result(result_value)
    integer :: summed(0:6304)
    integer :: squared(0:6304)
    integer :: sampled(0:6143)
    integer :: digest, scan_id, x, y, row_sum, row_square, pixel, run, left, right, top, bottom, area, ul, ur, ll, lr, local_sum, local_square, avg, spread, cut
    digest = 17
    scan_id = 0
    do while (scan_id < 32)
      x = 0
      do while (x < 97)
        summed(x) = 0
        squared(x) = 0
        x = (x + 1)
      end do
      y = 0
      do while (y < 64)
        row_sum = 0
        row_square = 0
        summed(((y + 1) * 97)) = 0
        squared(((y + 1) * 97)) = 0
        x = 0
        do while (x < 96)
          pixel = (126 + mod((((x * 13) + (19 * (y / 11))) + (7 * scan_id)), 113))
          if (mod(((x + (y * 7)) + ((scan_id / 2) * 13)), 31) < 8) then
            pixel = ((pixel / 3) + mod((x * y), 19))
          end if
          sampled(((y * 96) + x)) = pixel
          row_sum = (row_sum + pixel)
          row_square = (row_square + (pixel * pixel))
          summed(((((y + 1) * 97) + x) + 1)) = (row_sum + summed((((y * 97) + x) + 1)))
          squared(((((y + 1) * 97) + x) + 1)) = (row_square + squared((((y * 97) + x) + 1)))
          x = (x + 1)
        end do
        y = (y + 1)
      end do
      y = 0
      do while (y < 64)
        x = 0
        run = 0
        do while (x < 96)
          left = 0
          right = 96
          top = 0
          bottom = 64
          if (x >= 5) then
            left = (x - 5)
          end if
          if (x < 90) then
            right = (x + 6)
          end if
          if (y >= 4) then
            top = (y - 4)
          end if
          if (y < 59) then
            bottom = (y + 5)
          end if
          area = ((right - left) * (bottom - top))
          ul = ((top * 97) + left)
          ur = ((top * 97) + right)
          ll = ((bottom * 97) + left)
          lr = ((bottom * 97) + right)
          local_sum = (((summed(lr) + summed(ul)) - summed(ur)) - summed(ll))
          local_square = (((squared(lr) + squared(ul)) - squared(ur)) - squared(ll))
          avg = (local_sum / area)
          spread = ((local_square / area) - (avg * avg))
          cut = (avg - 9)
          if (spread > 2600) then
            cut = (avg - 18)
          end if
          if (sampled(((y * 96) + x)) < cut) then
            run = (run + 1)
          else if (run > 0) then
            digest = mix(digest, (((x - run) * 128) + run))
            run = 0
          end if
          x = (x + 1)
        end do
        if (run > 0) then
          digest = mix(digest, (((96 - run) * 128) + run))
        end if
        digest = mix(digest, (16384 + y))
        y = (y + 1)
      end do
      scan_id = (scan_id + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
