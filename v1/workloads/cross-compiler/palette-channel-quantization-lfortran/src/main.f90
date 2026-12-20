program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Selects a 16-color palette with weighted mixture splitting and remaps pixels by nearest color.

  integer function benchmark() result(result_value)
    integer :: pixels(0:4095)
    integer :: weights(0:511)
    integer :: group_lo(0:15)
    integer :: group_hi(0:15)
    integer :: palette(0:15)
    integer :: digest, frame, index, x, y, r, g, b, packed, groups, selected, best, group_id, lo, hi, count, color, cost, left_count, sr, sg, sb, weight, distance, nearest, dr, dg, db, error_value
    digest = 17
    frame = 0
    do while (frame < 28)
      index = 0
      do while (index < 512)
        weights(index) = 0
        index = (index + 1)
      end do
      index = 0
      do while (index < 4096)
        x = mod(index, 64)
        y = (index / 64)
        r = mod(((((x / 9) + (y / 15)) + (frame * 31)) + mod(index, 5)), 8)
        g = mod(((((y / 6) + (x / 11)) + (frame * 17)) + mod(index, 7)), 8)
        b = mod(((((x / 11) + (y / 13)) + (frame * 13)) + mod(index, 3)), 8)
        packed = (((r * 64) + (g * 8)) + b)
        pixels(index) = packed
        weights(packed) = (weights(packed) + 1)
        index = (index + 1)
      end do
      group_lo(0) = 0
      group_hi(0) = 511
      groups = 1
      do while (groups < 16)
        selected = 0
        best = 0
        group_id = 0
        do while (group_id < groups)
          lo = group_lo(group_id)
          hi = group_hi(group_id)
          count = 0
          color = lo
          do while (color <= hi)
            count = (count + weights(color))
            color = (color + 1)
          end do
          cost = (count * (hi - lo))
          if (cost > best) then
            best = cost
            selected = group_id
          end if
          group_id = (group_id + 1)
        end do
        lo = group_lo(selected)
        hi = group_hi(selected)
        count = 0
        color = lo
        do while (color <= hi)
          count = (count + weights(color))
          color = (color + 1)
        end do
        color = lo
        left_count = weights(color)
        do while (((2 * left_count) < count) .and. (color < (hi - 1)))
          color = (color + 1)
          left_count = (left_count + weights(color))
        end do
        group_hi(selected) = color
        group_lo(groups) = (color + 1)
        group_hi(groups) = hi
        groups = (groups + 1)
      end do
      group_id = 0
      do while (group_id < groups)
        color = group_lo(group_id)
        count = 0
        sr = 0
        sg = 0
        sb = 0
        do while (color <= group_hi(group_id))
          weight = weights(color)
          count = (count + weight)
          sr = (sr + (weight * (color / 64)))
          sg = (sg + (weight * mod((color / 8), 8)))
          sb = (sb + (weight * mod(color, 8)))
          color = (color + 1)
        end do
        palette(group_id) = 0
        if (count > 0) then
          palette(group_id) = ((((sr / count) * 64) + ((sg / count) * 8)) + (sb / count))
        end if
        digest = mix(digest, palette(group_id))
        group_id = (group_id + 1)
      end do
      index = 0
      do while (index < 4096)
        color = pixels(index)
        r = (color / 64)
        g = mod((color / 8), 8)
        b = mod(color, 8)
        distance = 1000
        nearest = 0
        group_id = 0
        do while (group_id < groups)
          color = palette(group_id)
          dr = (r - (color / 64))
          dg = (g - mod((color / 8), 8))
          db = (b - mod(color, 8))
          error_value = ((((dr * dr) * 2) + ((dg * dg) * 3)) + (db * db))
          if (error_value < distance) then
            distance = error_value
            nearest = group_id
          end if
          group_id = (group_id + 1)
        end do
        digest = mix(digest, nearest)
        index = (index + 1)
      end do
      frame = (frame + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
