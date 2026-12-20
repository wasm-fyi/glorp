program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Computes fill levels and stormwater storage for tiled terrain with a boundary-seeded priority flood.

  integer function benchmark() result(result_value)
    integer :: heights(0:1791)
    integer :: levels(0:1791)
    integer :: heap_cell(0:1791)
    integer :: heap_level(0:1791)
    integer :: digest, storm, used, cell, x, y, height, slot, sorting, parent, replacement, priority, child, direction, neighbor, cap
    digest = 17
    storm = 0
    do while (storm < 16)
      used = 0
      cell = 0
      do while (cell < 1792)
        x = mod(cell, 56)
        y = (cell / 56)
        height = (30 + mod((((x * 37) + (y * 19)) + (storm * 31)), 35))
        height = (height + mod(((((x / 7) * (y / 5)) * 19) + (storm * 13)), 107))
        heights(cell) = height
        levels(cell) = 0
        if ((x == 0) .or. (x == 55) .or. (y == 0) .or. (y == 31)) then
          levels(cell) = height
          slot = used
          sorting = 1
          do while ((slot > 0) .and. (sorting > 0))
            parent = ((slot - 1) / 2)
            if (heap_level(parent) > height) then
              heap_level(slot) = heap_level(parent)
              heap_cell(slot) = heap_cell(parent)
              slot = parent
            else
              sorting = 0
            end if
          end do
          heap_level(slot) = height
          heap_cell(slot) = cell
          used = (used + 1)
        end if
        cell = (cell + 1)
      end do
      do while (used > 0)
        cell = heap_cell(0)
        height = heap_level(0)
        used = (used - 1)
        replacement = heap_cell(used)
        priority = heap_level(used)
        slot = 0
        sorting = 1
        do while (sorting > 0)
          child = ((slot * 2) + 1)
          if (child >= used) then
            sorting = 0
          else
            if ((child + 1) < used) then
              if (heap_level((child + 1)) < heap_level(child)) then
                child = (child + 1)
              end if
            end if
            if (heap_level(child) < priority) then
              heap_level(slot) = heap_level(child)
              heap_cell(slot) = heap_cell(child)
              slot = child
            else
              sorting = 0
            end if
          end if
        end do
        heap_level(slot) = priority
        heap_cell(slot) = replacement
        direction = 0
        do while (direction < 4)
          neighbor = cell
          if ((direction == 0) .and. (mod(cell, 56) > 0)) then
            neighbor = (cell - 1)
          else if ((direction == 1) .and. (mod(cell, 56) < 55)) then
            neighbor = (cell + 1)
          else if ((direction == 2) .and. (cell >= 56)) then
            neighbor = (cell - 56)
          else if ((direction == 3) .and. (cell < 1736)) then
            neighbor = (cell + 56)
          end if
          if (levels(neighbor) == 0) then
            cap = heights(neighbor)
            if (cap < height) then
              cap = height
            end if
            levels(neighbor) = cap
            slot = used
            sorting = 1
            do while ((slot > 0) .and. (sorting > 0))
              parent = ((slot - 1) / 2)
              if (heap_level(parent) > cap) then
                heap_level(slot) = heap_level(parent)
                heap_cell(slot) = heap_cell(parent)
                slot = parent
              else
                sorting = 0
              end if
            end do
            heap_level(slot) = cap
            heap_cell(slot) = neighbor
            used = (used + 1)
          end if
          direction = (direction + 1)
        end do
      end do
      cell = 0
      do while (cell < 1792)
        digest = mix(digest, (levels(cell) - heights(cell)))
        cell = (cell + 1)
      end do
      storm = (storm + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
