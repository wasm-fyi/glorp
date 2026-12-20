program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Counts intersecting service zones in building plans with bucketed start events and an active box set.

  integer function benchmark() result(result_value)
    integer :: head_at(0:255)
    integer :: next_box(0:1024)
    integer :: right_edge(0:1024)
    integer :: top_edge(0:1024)
    integer :: bottom_edge(0:1024)
    integer :: active_box(0:1024)
    integer :: digest, floor_id, x, box, y, active_count, old, kept, overlaps, covered, i, other, y_lo, y_hi, right
    digest = 17
    floor_id = 0
    do while (floor_id < 24)
      x = 0
      do while (x < 256)
        head_at(x) = 0
        x = (x + 1)
      end do
      box = 1
      do while (box <= 1024)
        x = mod((((box * 37) + (floor_id * 43)) + ((box / 13) * 17)), 256)
        y = mod((((box * 79) + (floor_id * 11)) + (mod(box, 17) * 7)), 512)
        right_edge(box) = ((x + 2) + mod(((box * 13) + floor_id), 35))
        bottom_edge(box) = y
        top_edge(box) = ((y + 2) + mod(((box * 11) + (floor_id * 17)), 50))
        next_box(box) = head_at(x)
        head_at(x) = box
        box = (box + 1)
      end do
      active_count = 0
      x = 0
      do while (x < 256)
        old = 0
        kept = 0
        do while (old < active_count)
          box = active_box(old)
          if (right_edge(box) > x) then
            active_box(kept) = box
            kept = (kept + 1)
          end if
          old = (old + 1)
        end do
        active_count = kept
        box = head_at(x)
        do while (box > 0)
          overlaps = 0
          covered = 0
          i = 0
          do while (i < active_count)
            other = active_box(i)
            y_lo = bottom_edge(box)
            y_hi = top_edge(box)
            if (bottom_edge(other) > y_lo) then
              y_lo = bottom_edge(other)
            end if
            if (top_edge(other) < y_hi) then
              y_hi = top_edge(other)
            end if
            if (y_lo < y_hi) then
              overlaps = (overlaps + 1)
              right = right_edge(box)
              if (right_edge(other) < right) then
                right = right_edge(other)
              end if
              covered = (covered + ((right - x) * (y_hi - y_lo)))
            end if
            i = (i + 1)
          end do
          digest = mix(digest, overlaps)
          digest = mix(digest, covered)
          active_box(active_count) = box
          active_count = (active_count + 1)
          box = next_box(box)
        end do
        x = (x + 1)
      end do
      floor_id = (floor_id + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
