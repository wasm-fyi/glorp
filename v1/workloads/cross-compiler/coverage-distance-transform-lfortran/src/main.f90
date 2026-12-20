program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Computes exact nearest-hub squared distances with separable one-dimensional lower envelopes.

  integer function benchmark() result(result_value)
    integer :: base_map(0:3071)
    integer :: horizontal(0:3071)
    integer :: result_map(0:3071)
    integer :: ridge(0:63)
    integer :: boundary(0:63)
    integer :: digest, district, x, axis, lines, span, stride, line_id, origin, size, pos, p, current, start_at, searching, prior, q, previous, numerator, denominator, v, next_id, choosing, source_id, delta
    digest = 17
    district = 0
    do while (district < 22)
      x = 0
      do while (x < 3072)
        base_map(x) = 16384
        if (mod((((x * 97) + ((x / 29) * 43)) + (17 * district)), 199) < 4) then
          base_map(x) = 0
        end if
        x = (x + 1)
      end do
      axis = 0
      do while (axis < 2)
        lines = 48
        span = 64
        stride = 1
        if (axis == 1) then
          lines = 64
          span = 48
          stride = 64
        end if
        line_id = 0
        do while (line_id < lines)
          origin = (line_id * 64)
          if (axis == 1) then
            origin = line_id
          end if
          size = 1
          ridge(0) = 0
          boundary(0) = (-16384)
          pos = 1
          do while (pos < span)
            p = (origin + (pos * stride))
            current = base_map(p)
            if (axis == 1) then
              current = horizontal(p)
            end if
            start_at = 0
            searching = 1
            do while (searching > 0)
              prior = ridge((size - 1))
              q = (origin + (prior * stride))
              previous = base_map(q)
              if (axis == 1) then
                previous = horizontal(q)
              end if
              numerator = (((current + (pos * pos)) - previous) - (prior * prior))
              denominator = (2 * (pos - prior))
              start_at = (numerator / denominator)
              if ((numerator > 0) .and. (mod(numerator, denominator) > 0)) then
                start_at = (start_at + 1)
              end if
              if (start_at > boundary((size - 1))) then
                searching = 0
              else
                size = (size - 1)
              end if
            end do
            ridge(size) = pos
            boundary(size) = start_at
            size = (size + 1)
            pos = (pos + 1)
          end do
          v = 0
          pos = 0
          do while (pos < span)
            next_id = (v + 1)
            choosing = 1
            do while ((next_id < size) .and. (choosing > 0))
              if (boundary(next_id) <= pos) then
                v = next_id
                next_id = (next_id + 1)
              else
                choosing = 0
              end if
            end do
            source_id = ridge(v)
            delta = (pos - source_id)
            q = (origin + (source_id * stride))
            p = (origin + (pos * stride))
            if (axis == 0) then
              horizontal(p) = (base_map(q) + (delta * delta))
            else
              result_map(p) = (horizontal(q) + (delta * delta))
            end if
            pos = (pos + 1)
          end do
          line_id = (line_id + 1)
        end do
        axis = (axis + 1)
      end do
      x = 0
      do while (x < 3072)
        digest = mix(digest, result_map(x))
        x = (x + 1)
      end do
      district = (district + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
