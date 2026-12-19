program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Removes six minimum-energy vertical seams from each of eight grayscale panoramas.

  integer function benchmark() result(result_value)
    integer :: pixels(0:5119)
    integer :: costs(0:5119)
    integer :: parents(0:5119)
    integer :: seam(0:63)
    integer :: digest, frame, y, x, width, p, l, r, u, d, gx, gy, energy, parent, best, candidate
    digest = 17
    frame = 0
    do while (frame < 8)
      y = 0
      do while (y < 64)
        x = 0
        do while (x < 80)
          pixels(((y * 80) + x)) = mod((((((x * x) + (y * 31)) + ((x * y) * 3)) + (((x / 11) * (y / 9)) * 17)) + (frame * (101 + x))), 256)
          x = (x + 1)
        end do
        y = (y + 1)
      end do
      width = 80
      do while (width > 74)
        y = 0
        do while (y < 64)
          x = 0
          do while (x < width)
            p = ((y * 80) + x)
            l = p
            r = p
            u = p
            d = p
            if (x > 0) then
              l = (p - 1)
            end if
            if ((x + 1) < width) then
              r = (p + 1)
            end if
            if (y > 0) then
              u = (p - 80)
            end if
            if (y < 63) then
              d = (p + 80)
            end if
            gx = (pixels(r) - pixels(l))
            gy = (pixels(d) - pixels(u))
            energy = ((gx * gx) + (gy * gy))
            parent = x
            if (y > 0) then
              if (x > 0) then
                parent = (x - 1)
              end if
              if (costs(u) < costs((((y * 80) - 80) + parent))) then
                parent = x
              end if
              if ((x + 1) < width) then
                if (costs((u + 1)) < costs((((y * 80) - 80) + parent))) then
                  parent = (x + 1)
                end if
              end if
              energy = (energy + costs((((y * 80) - 80) + parent)))
            end if
            costs(p) = energy
            parents(p) = parent
            x = (x + 1)
          end do
          y = (y + 1)
        end do
        best = 0
        candidate = 1
        do while (candidate < width)
          if (costs((5040 + candidate)) < costs((5040 + best))) then
            best = candidate
          end if
          candidate = (candidate + 1)
        end do
        digest = mix(digest, mod(costs((5040 + best)), 16777213))
        y = 64
        do while (y > 0)
          y = (y - 1)
          seam(y) = best
          best = parents(((y * 80) + best))
        end do
        y = 0
        do while (y < 64)
          x = seam(y)
          digest = mix(digest, x)
          do while ((x + 1) < width)
            pixels(((y * 80) + x)) = pixels((((y * 80) + x) + 1))
            x = (x + 1)
          end do
          y = (y + 1)
        end do
        width = (width - 1)
      end do
      y = 0
      do while (y < 64)
        x = 0
        do while (x < width)
          digest = mix(digest, pixels(((y * 80) + x)))
          x = (x + 1)
        end do
        y = (y + 1)
      end do
      frame = (frame + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
