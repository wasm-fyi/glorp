program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Clips survey mesh triangles to map tiles and accumulates conserved signed polygon area.

  integer function benchmark() result(result_value)
    integer :: x_points(0:11)
    integer :: y_points(0:11)
    integer :: next_x(0:11)
    integer :: next_y(0:11)
    integer :: digest, tile, triangle, i, count, boundary, clips, axis, cutoff, direction, prior, a, b, av, bv, low, high, other, signed_area, next_point
    digest = 17
    tile = 0
    do while (tile < 28)
      triangle = 0
      do while (triangle < 576)
        i = 0
        do while (i < 3)
          x_points(i) = mod(((((triangle * 173) + (((triangle / 17) * i) * 31)) + (tile * 13)) + (i * 137)), 384)
          y_points(i) = mod(((((triangle * 131) + (((triangle / 19) * i) * 17)) + (tile * 43)) + (i * 163)), 384)
          i = (i + 1)
        end do
        count = 3
        boundary = 0
        do while ((boundary < 4) .and. (count > 0))
          clips = 0
          axis = mod(boundary, 2)
          cutoff = 64
          direction = 1
          if (boundary > 1) then
            cutoff = 320
            direction = (-1)
          end if
          i = 0
          do while (i < count)
            prior = mod(((i + count) - 1), count)
            a = x_points(prior)
            b = x_points(i)
            av = y_points(prior)
            bv = y_points(i)
            if (axis == 1) then
              a = y_points(prior)
              b = y_points(i)
              av = x_points(prior)
              bv = x_points(i)
            end if
            low = ((a - cutoff) * direction)
            high = ((b - cutoff) * direction)
            if (((low < 0) .and. (high >= 0)) .or. ((low >= 0) .and. (high < 0))) then
              other = (av + (((bv - av) * (cutoff - a)) / (b - a)))
              if (axis == 0) then
                next_x(clips) = cutoff
                next_y(clips) = other
              else
                next_x(clips) = other
                next_y(clips) = cutoff
              end if
              clips = (clips + 1)
            end if
            if (high >= 0) then
              next_x(clips) = x_points(i)
              next_y(clips) = y_points(i)
              clips = (clips + 1)
            end if
            i = (i + 1)
          end do
          i = 0
          do while (i < clips)
            x_points(i) = next_x(i)
            y_points(i) = next_y(i)
            i = (i + 1)
          end do
          count = clips
          boundary = (boundary + 1)
        end do
        signed_area = 0
        i = 0
        do while (i < count)
          next_point = mod((i + 1), count)
          signed_area = ((signed_area + (x_points(i) * y_points(next_point))) - (x_points(next_point) * y_points(i)))
          i = (i + 1)
        end do
        if (signed_area < 0) then
          signed_area = (0 - signed_area)
        end if
        digest = mix(digest, count)
        digest = mix(digest, signed_area)
        triangle = (triangle + 1)
      end do
      tile = (tile + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
