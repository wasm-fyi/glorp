program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Performs three levels of reversible integer Haar lifting and hard-threshold denoising on tiled scanner images.

  integer function benchmark() result(result_value)
    integer :: image(0:4095)
    integer :: lifting(0:63)
    integer :: digest, tile, pos, y, x, span, axis, scan, starting, stride, pair, half, p, a, d, pixel, detail, avg
    digest = 17
    tile = 0
    do while (tile < 28)
      pos = 0
      do while (pos < 4096)
        y = (pos / 64)
        x = mod(pos, 64)
        image(pos) = (mod(((((x * 13) + (y * 17)) + (((x / 9) * (y / 13)) * 71)) + (tile * 19)), 257) + mod((((x * y) * 31) + tile), 23))
        pos = (pos + 1)
      end do
      span = 64
      do while (span > 8)
        axis = 0
        do while (axis < 2)
          scan = 0
          do while (scan < span)
            starting = (scan * 64)
            stride = 1
            if (axis == 1) then
              starting = scan
              stride = 64
            end if
            pair = 0
            half = (span / 2)
            do while (pair < half)
              p = (starting + ((pair * 2) * stride))
              a = image(p)
              d = (image((p + stride)) - a)
              lifting(pair) = (a + (d / 2))
              lifting((pair + half)) = d
              pair = (pair + 1)
            end do
            pixel = 0
            do while (pixel < span)
              image((starting + (pixel * stride))) = lifting(pixel)
              pixel = (pixel + 1)
            end do
            scan = (scan + 1)
          end do
          axis = (axis + 1)
        end do
        span = (span / 2)
      end do
      pos = 0
      do while (pos < 4096)
        if (((pos / 64) >= 8) .or. (mod(pos, 64) >= 8)) then
          detail = image(pos)
          if ((detail > (-13)) .and. (detail < 13)) then
            image(pos) = 0
          end if
        end if
        pos = (pos + 1)
      end do
      span = 16
      do while (span <= 64)
        axis = 0
        do while (axis < 2)
          scan = 0
          do while (scan < span)
            starting = scan
            stride = 64
            if (axis == 1) then
              starting = (scan * 64)
              stride = 1
            end if
            pair = 0
            half = (span / 2)
            do while (pair < half)
              avg = image((starting + (pair * stride)))
              d = image((starting + ((pair + half) * stride)))
              a = (avg - (d / 2))
              lifting((2 * pair)) = a
              lifting(((2 * pair) + 1)) = (a + d)
              pair = (pair + 1)
            end do
            pixel = 0
            do while (pixel < span)
              image((starting + (pixel * stride))) = lifting(pixel)
              pixel = (pixel + 1)
            end do
            scan = (scan + 1)
          end do
          axis = (axis + 1)
        end do
        span = (span * 2)
      end do
      pos = 0
      do while (pos < 4096)
        digest = mix(digest, (image(pos) + 1024))
        pos = (pos + 1)
      end do
      tile = (tile + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
