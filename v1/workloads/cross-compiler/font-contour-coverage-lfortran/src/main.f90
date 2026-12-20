program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Rasterizes deterministic polygonal glyph outlines with scanline edge intersections and even-odd supersampling.

  integer function benchmark() result(result_value)
    integer :: vertices_x(0:19)
    integer :: vertices_y(0:19)
    integer :: crossings(0:19)
    integer :: coverage(0:63)
    integer :: digest, glyph, vertex, x, y, row, col, subpixel, position, n, next_vertex, low, high, y_low, y_high, x_low, x_high, dy, numerator, crossing, slot, moving, pair_index, px, stop
    digest = 17
    glyph = 0
    do while (glyph < 48)
      vertex = 0
      do while (vertex < 20)
        x = (18 + mod(((vertex * 37) + (glyph * 17)), 29))
        y = (8 + mod(((vertex * 73) + (glyph * 23)), 112))
        if (mod(vertex, 10) >= 5) then
          x = (102 - x)
        end if
        vertices_x(vertex) = x
        vertices_y(vertex) = y
        vertex = (vertex + 1)
      end do
      row = 0
      do while (row < 64)
        col = 0
        do while (col < 64)
          coverage(col) = 0
          col = (col + 1)
        end do
        subpixel = 0
        do while (subpixel < 2)
          position = ((2 * row) + subpixel)
          n = 0
          vertex = 0
          do while (vertex < 20)
            next_vertex = (vertex + 1)
            if (mod(vertex, 10) == 9) then
              next_vertex = (vertex - 9)
            end if
            low = vertex
            high = next_vertex
            if (vertices_y(low) > vertices_y(high)) then
              low = next_vertex
              high = vertex
            end if
            y_low = vertices_y(low)
            y_high = vertices_y(high)
            if ((position >= y_low) .and. (position < y_high)) then
              x_low = vertices_x(low)
              x_high = vertices_x(high)
              dy = (y_high - y_low)
              numerator = ((x_low * (y_high - position)) + (x_high * (position - y_low)))
              crossing = (numerator / dy)
              slot = n
              moving = 1
              do while ((slot > 0) .and. (moving > 0))
                if (crossings((slot - 1)) > crossing) then
                  crossings(slot) = crossings((slot - 1))
                  slot = (slot - 1)
                else
                  moving = 0
                end if
              end do
              crossings(slot) = crossing
              n = (n + 1)
            end if
            vertex = (vertex + 1)
          end do
          pair_index = 0
          do while ((pair_index + 1) < n)
            px = crossings(pair_index)
            stop = crossings((pair_index + 1))
            do while (px < stop)
              col = (px / 2)
              coverage(col) = (coverage(col) + 1)
              px = (px + 1)
            end do
            pair_index = (pair_index + 2)
          end do
          subpixel = (subpixel + 1)
        end do
        col = 0
        do while (col < 64)
          digest = mix(digest, coverage(col))
          col = (col + 1)
        end do
        row = (row + 1)
      end do
      glyph = (glyph + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
