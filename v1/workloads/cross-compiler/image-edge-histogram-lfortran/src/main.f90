program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Sobel gradients, non-maximum suppression and orientation histograms.

  integer function absolute(x) result(result_value)
    integer :: x
    if (x < 0) then
      result_value = (-x)
      return
    end if
    result_value = x
    return
  end function absolute

  integer function benchmark() result(result_value)
    integer :: pixels(0:12287)
    integer :: gradient(0:12287)
    integer :: orientation(0:12287)
    integer :: histogram(0:191)
    integer :: digest, frame, i, x, y, p, a, b, c, d, f, g, h, j, gx, gy, ax, ay, dir, offset, weight, bin
    digest = 17
    frame = 0
    do while (frame < 14)
      i = 0
      do while (i < 12288)
        x = mod(i, 128)
        y = (i / 128)
        pixels(i) = mod(((((x * x) + (y * 9)) + (frame * 21)) + (((x / 23) * (y / 14)) * 71)), 256)
        gradient(i) = 0
        i = (i + 1)
      end do
      i = 0
      do while (i < 192)
        histogram(i) = 0
        i = (i + 1)
      end do
      y = 1
      do while (y < 95)
        x = 1
        do while (x < 127)
          p = ((y * 128) + x)
          a = pixels((p - 129))
          b = pixels((p - 128))
          c = pixels((p - 127))
          d = pixels((p - 1))
          f = pixels((p + 1))
          g = pixels((p + 127))
          h = pixels((p + 128))
          j = pixels((p + 129))
          gx = (((((c + (2 * f)) + j) - a) - (2 * d)) - g)
          gy = (((((g + (2 * h)) + j) - a) - (2 * b)) - c)
          ax = absolute(gx)
          ay = absolute(gy)
          dir = 0
          if ((ay * 2) < ax) then
            dir = 0
          else if ((ax * 2) < ay) then
            dir = 1
          else if ((gx * gy) >= 0) then
            dir = 2
          else
            dir = 3
          end if
          orientation(p) = dir
          gradient(p) = (ax + ay)
          x = (x + 1)
        end do
        y = (y + 1)
      end do
      y = 1
      do while (y < 95)
        x = 1
        do while (x < 127)
          p = ((y * 128) + x)
          dir = orientation(p)
          offset = 1
          if (dir == 1) then
            offset = 128
          else if (dir == 2) then
            offset = 129
          else if (dir == 3) then
            offset = 127
          end if
          weight = gradient(p)
          if ((weight > gradient((p - offset))) .and. (weight >= gradient((p + offset)))) then
            bin = (((((y / 16) * 8) + (x / 16)) * 4) + dir)
            histogram(bin) = (histogram(bin) + weight)
          end if
          x = (x + 1)
        end do
        y = (y + 1)
      end do
      i = 0
      do while (i < 192)
        digest = mix(digest, histogram(i))
        i = (i + 1)
      end do
      frame = (frame + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
