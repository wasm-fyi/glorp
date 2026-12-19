program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Dijkstra routing over a directed cost grid with intermittent blocked roads.

  integer function relax(here, there, weight, dist, todo) result(result_value)
    integer :: here, there, weight
    integer :: dist(0:767)
    integer :: todo(0:767)
    if ((todo(there) == 0) .and. ((dist(here) + weight) < dist(there))) then
      dist(there) = (dist(here) + weight)
    end if
    result_value = 0
    return
  end function relax

  integer function benchmark() result(result_value)
    integer :: dist(0:767)
    integer :: todo(0:767)
    integer :: digest, source, i, work, here, best, cost
    integer :: discarded
    digest = 17
    source = 0
    do while (source < 8)
      i = 0
      do while (i < 768)
        dist(i) = 100000
        todo(i) = 0
        i = (i + 1)
      end do
      dist((source * 91)) = 0
      work = 0
      do while (work < 768)
        here = (-1)
        best = 100000
        i = 0
        do while (i < 768)
          if ((todo(i) == 0) .and. (dist(i) < best)) then
            here = i
            best = dist(i)
          end if
          i = (i + 1)
        end do
        if (here < 0) then
          exit
        end if
        todo(here) = 1
        cost = mod(((here * 97) + (source * 11)), 31)
        if ((mod(here, 32) /= 0) .and. (cost /= 5)) then
          discarded = relax(here, (here - 1), (cost + 1), dist, todo)
        end if
        if ((mod(here, 32) /= 31) .and. (cost /= 7)) then
          discarded = relax(here, (here + 1), (cost + 3), dist, todo)
        end if
        if ((here >= 32) .and. (cost /= 11)) then
          discarded = relax(here, (here - 32), (mod((cost * 3), 19) + 2), dist, todo)
        end if
        if ((here < 736) .and. (cost /= 13)) then
          discarded = relax(here, (here + 32), (mod((cost * 7), 23) + 1), dist, todo)
        end if
        work = (work + 1)
      end do
      i = 0
      do while (i < 768)
        digest = mix(digest, dist(i))
        i = (i + 1)
      end do
      source = (source + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
