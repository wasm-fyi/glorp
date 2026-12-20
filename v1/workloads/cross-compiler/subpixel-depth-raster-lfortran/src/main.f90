program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Rasterizes projected triangles at pixel centers using integer edges and interpolated depth.

  integer function benchmark() result(result_value)
    integer :: depth(0:2303)
    integer :: materials(0:2303)
    integer :: digest, render_id, cell, triangle, x0, x1, x2, y0, y1, y2, z0, z1, z2, right, bottom, area, direction, y, x, test_x, test_y, w0, w1, w2, estimated
    digest = 17
    render_id = 0
    do while (render_id < 16)
      cell = 0
      do while (cell < 2304)
        depth(cell) = 65536
        materials(cell) = 0
        cell = (cell + 1)
      end do
      triangle = 0
      do while (triangle < 160)
        x0 = mod(((triangle * 97) + (render_id * 59)), 190)
        x1 = ((x0 + 3) + mod(((triangle * 31) + (render_id * 17)), 34))
        x2 = (x0 + mod(((triangle * 71) + (render_id * 19)), 37))
        y0 = mod(((triangle * 43) + (render_id * 71)), 190)
        y1 = (y0 + mod(((triangle * 83) + (render_id * 13)), 39))
        y2 = ((y0 + 3) + mod(((triangle * 59) + (render_id * 29)), 32))
        z0 = (32 + mod(((triangle * 71) + (render_id * 31)), 919))
        z1 = (32 + mod(((triangle * 59) + (render_id * 53)), 919))
        z2 = (32 + mod(((triangle * 131) + (render_id * 13)), 919))
        right = x1
        if (x2 > right) then
          right = x2
        end if
        bottom = y1
        if (y2 > bottom) then
          bottom = y2
        end if
        area = (((x1 - x0) * (y2 - y0)) - ((y1 - y0) * (x2 - x0)))
        if (area /= 0) then
          direction = 1
          if (area < 0) then
            area = (0 - area)
            direction = (-1)
          end if
          y = (y0 / 4)
          do while ((y < 48) .and. (((y * 4) + 2) <= bottom))
            x = (x0 / 4)
            do while ((x < 48) .and. (((x * 4) + 2) <= right))
              test_x = ((x * 4) + 2)
              test_y = ((y * 4) + 2)
              w0 = ((((x2 - x1) * (test_y - y1)) - ((y2 - y1) * (test_x - x1))) * direction)
              w1 = ((((x0 - x2) * (test_y - y2)) - ((y0 - y2) * (test_x - x2))) * direction)
              w2 = ((area - w0) - w1)
              if ((w0 >= 0) .and. (w1 >= 0) .and. (w2 >= 0)) then
                cell = ((y * 48) + x)
                estimated = ((((w0 * z0) + (w1 * z1)) + (w2 * z2)) / area)
                if (estimated < depth(cell)) then
                  depth(cell) = estimated
                  materials(cell) = (1 + mod(((triangle * 31) + (render_id * 17)), 79))
                end if
              end if
              x = (x + 1)
            end do
            y = (y + 1)
          end do
        end if
        triangle = (triangle + 1)
      end do
      cell = 0
      do while (cell < 2304)
        if (materials(cell) > 0) then
          digest = mix(digest, cell)
          digest = mix(digest, ((materials(cell) * 1024) + depth(cell)))
        end if
        cell = (cell + 1)
      end do
      render_id = (render_id + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
