program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Places map labels at candidate anchors while scoring overlap, viewport clipping and crowding.

  integer function benchmark() result(result_value)
    integer :: occupancy(0:3071)
    integer :: weight_map(0:3071)
    integer :: feature_x(0:175)
    integer :: feature_y(0:175)
    integer :: digest, map_tile, pos, col, row, feature, x, y, width, height, chosen, best_x, best_y, winning, anchor, left, top, score
    digest = 17
    map_tile = 0
    do while (map_tile < 18)
      pos = 0
      do while (pos < 3072)
        occupancy(pos) = 0
        col = mod(pos, 64)
        row = (pos / 64)
        weight_map(pos) = mod(((((col * 17) + (row * 29)) + (map_tile * 47)) + (((col / 7) * (row / 5)) * 13)), 11)
        pos = (pos + 1)
      end do
      feature = 0
      do while (feature < 176)
        x = mod((((feature * 73) + (((feature / 13) * map_tile) * 17)) + (map_tile * 19)), 64)
        y = mod((((feature * 31) + (((feature / 11) * map_tile) * 17)) + (map_tile * 73)), 48)
        if (mod((feature + map_tile), 5) < 3) then
          x = (21 + mod(((feature * 97) + (map_tile * 17)), 24))
          y = (12 + mod(((feature * 53) + (map_tile * 43)), 21))
        end if
        feature_x(feature) = x
        feature_y(feature) = y
        occupancy(((y * 64) + x)) = (occupancy(((y * 64) + x)) + 1)
        feature = (feature + 1)
      end do
      feature = 0
      do while (feature < 176)
        width = (4 + mod(((feature * 13) + (map_tile * 17)), 18))
        height = (2 + mod(((feature * 43) + (map_tile * 31)), 5))
        chosen = 8
        best_x = 0
        best_y = 0
        winning = 1000000
        anchor = 0
        do while (anchor < 8)
          left = feature_x(feature)
          top = feature_y(feature)
          if (mod(anchor, 4) == 0) then
            left = (left + 2)
          else if (mod(anchor, 4) == 1) then
            left = ((left - width) - 1)
          else if (mod(anchor, 4) == 2) then
            left = (left - (width / 2))
          else
            left = (left - (width / 3))
          end if
          if (anchor < 4) then
            top = (top + 1)
          else
            top = ((top - height) - 1)
          end if
          if ((left >= 0) .and. (top >= 0) .and. ((left + width) <= 64) .and. ((top + height) <= 48)) then
            score = anchor
            row = 0
            do while (row < height)
              col = 0
              do while (col < width)
                pos = ((((top + row) * 64) + left) + col)
                score = ((score + weight_map(pos)) + (occupancy(pos) * 31))
                col = (col + 1)
              end do
              row = (row + 1)
            end do
            if (score < winning) then
              winning = score
              chosen = anchor
              best_x = left
              best_y = top
            end if
          end if
          anchor = (anchor + 1)
        end do
        digest = mix(digest, chosen)
        if (chosen < 8) then
          row = 0
          do while (row < height)
            col = 0
            do while (col < width)
              pos = ((((best_y + row) * 64) + best_x) + col)
              occupancy(pos) = (occupancy(pos) + 1)
              col = (col + 1)
            end do
            row = (row + 1)
          end do
          digest = mix(digest, winning)
          digest = mix(digest, ((best_y * 64) + best_x))
        end if
        feature = (feature + 1)
      end do
      map_tile = (map_tile + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
