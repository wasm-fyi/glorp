program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Packs sprite rectangles into texture pages by skyline search with rotation and contact-based tie-breaking.

  integer function benchmark() result(result_value)
    integer :: columns(0:383)
    integer :: bounds(0:3)
    integer :: digest, atlas, x, page, sprite, natural_w, natural_h, winner_page, winner_x, winner_y, winner_w, winner_h, best, contact, rotate, width, height, base, y, sum, col, level, top, gap
    digest = 17
    atlas = 0
    do while (atlas < 12)
      x = 0
      do while (x < 384)
        columns(x) = 0
        x = (x + 1)
      end do
      page = 0
      do while (page < 4)
        bounds(page) = 0
        page = (page + 1)
      end do
      sprite = 0
      do while (sprite < 120)
        natural_w = (5 + mod((((sprite * 71) + ((sprite / 9) * 19)) + (atlas * 31)), 29))
        natural_h = (4 + mod((((sprite * 31) + ((sprite / 11) * 47)) + (atlas * 17)), 31))
        winner_page = 4
        winner_x = 0
        winner_y = 0
        winner_w = 0
        winner_h = 0
        best = 999999
        contact = 999999
        page = 0
        do while (page < 4)
          rotate = 0
          do while (rotate < 2)
            width = natural_w
            height = natural_h
            if (rotate == 1) then
              width = natural_h
              height = natural_w
            end if
            x = 0
            do while ((x + width) <= 96)
              base = ((page * 96) + x)
              y = 0
              sum = 0
              col = 0
              do while (col < width)
                level = columns((base + col))
                if (level > y) then
                  y = level
                end if
                sum = (sum + level)
                col = (col + 1)
              end do
              top = (y + height)
              gap = ((width * y) - sum)
              if ((top <= 384) .and. ((top < best) .or. ((top == best) .and. (gap < contact)))) then
                best = top
                contact = gap
                winner_page = page
                winner_x = x
                winner_y = y
                winner_w = width
                winner_h = height
              end if
              x = (x + 4)
            end do
            rotate = (rotate + 1)
          end do
          page = (page + 1)
        end do
        digest = mix(digest, winner_page)
        if (winner_page < 4) then
          digest = mix(digest, winner_x)
          digest = mix(digest, winner_y)
          digest = mix(digest, ((winner_w * 64) + winner_h))
          col = 0
          do while (col < winner_w)
            columns((((winner_page * 96) + winner_x) + col)) = best
            col = (col + 1)
          end do
          if (best > bounds(winner_page)) then
            bounds(winner_page) = best
          end if
        end if
        sprite = (sprite + 1)
      end do
      page = 0
      do while (page < 4)
        digest = mix(digest, bounds(page))
        page = (page + 1)
      end do
      atlas = (atlas + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
