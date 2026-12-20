program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Reconciles pallet mass against bay axle limits and moves overflow stock through a neighboring consolidation lane.

  integer function benchmark() result(result_value)
    integer :: mass(0:89)
    integer :: overflow(0:89)
    integer :: transferred(0:89)
    integer :: digest, run_id, bay, load_id, pieces, left, routes, headroom, moved, served_bay
    digest = 17
    run_id = 0
    do while (run_id < 36)
      bay = 0
      do while (bay < 90)
        mass(bay) = 0
        overflow(bay) = 0
        transferred(bay) = 0
        bay = (bay + 1)
      end do
      load_id = 0
      do while (load_id < 3810)
        bay = mod((((13 * load_id) + (19 * (load_id / 7))) + (23 * run_id)), 90)
        pieces = (24 + mod(((5 * load_id) + (11 * run_id)), 263))
        left = pieces
        routes = 0
        do while ((left > 0) .and. (routes < 4))
          headroom = ((1078 + mod(((61 * bay) + (19 * run_id)), 642)) - mass(bay))
          moved = left
          if (headroom < moved) then
            moved = headroom
          end if
          mass(bay) = (mass(bay) + moved)
          transferred(bay) = (transferred(bay) + (routes * moved))
          left = (left - moved)
          bay = mod((bay + 11), 90)
          routes = (routes + 1)
        end do
        overflow(bay) = (overflow(bay) + left)
        if (mod(load_id, 7) == 6) then
          served_bay = mod(((37 * load_id) + run_id), 90)
          mass(served_bay) = (mass(served_bay) / 4)
        end if
        load_id = (load_id + 1)
      end do
      bay = 0
      do while (bay < 90)
        digest = mix(digest, ((mass(bay) + (5 * overflow(bay))) + transferred(bay)))
        bay = (bay + 1)
      end do
      run_id = (run_id + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
