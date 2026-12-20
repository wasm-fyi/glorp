program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Computes minimum interchange costs for every pair of stops across commuter timetable snapshots.

  integer function benchmark() result(result_value)
    integer :: interchange(0:4095)
    integer :: digest, snapshot, pos, origin, destination, weight, via, first_leg, cost
    digest = 17
    snapshot = 0
    do while (snapshot < 16)
      pos = 0
      do while (pos < 4096)
        origin = (pos / 64)
        destination = mod(pos, 64)
        weight = 8192
        if (origin == destination) then
          weight = 0
        else if (mod((((origin * 17) + (destination * 31)) + (snapshot * 13)), 97) < 10) then
          weight = (1 + mod(((pos * 29) + (snapshot * 43)), 149))
        else if (destination == mod((origin + 1), 64)) then
          weight = (8 + mod((origin + snapshot), 23))
        end if
        interchange(pos) = weight
        pos = (pos + 1)
      end do
      via = 0
      do while (via < 64)
        origin = 0
        do while (origin < 64)
          first_leg = interchange(((origin * 64) + via))
          destination = 0
          do while (destination < 64)
            pos = ((origin * 64) + destination)
            cost = (first_leg + interchange(((via * 64) + destination)))
            if (cost < interchange(pos)) then
              interchange(pos) = cost
            end if
            destination = (destination + 1)
          end do
          origin = (origin + 1)
        end do
        via = (via + 1)
      end do
      pos = 0
      do while (pos < 4096)
        digest = mix(digest, interchange(pos))
        pos = (pos + 1)
      end do
      snapshot = (snapshot + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
