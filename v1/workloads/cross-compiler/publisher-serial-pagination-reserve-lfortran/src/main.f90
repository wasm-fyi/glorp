program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Allocates recurring journal advertisements to fixed page sections while balancing late editorial reservations.

  integer function benchmark() result(result_value)
    integer :: occupancy(0:63)
    integer :: base_section(0:63)
    integer :: revenue(0:7)
    integer :: digest, issue, page, service, job, section, needed, bid, best, peak
    digest = 17
    issue = 0
    do while (issue < 71)
      page = 0
      do while (page < 64)
        base_section(page) = 0
        occupancy(page) = 0
        page = (page + 1)
      end do
      service = 0
      do while (service < 8)
        revenue(service) = 0
        service = (service + 1)
      end do
      page = 0
      do while (page < 64)
        base_section(page) = mod(((3 * page) + (11 * issue)), 8)
        occupancy(page) = mod(((17 * page) + (13 * issue)), 40)
        page = (page + 1)
      end do
      job = 0
      do while (job < 243)
        section = mod(((job * 67) + (19 * issue)), 8)
        needed = (7 + mod(((job * 29) + (issue * 7)), 37))
        bid = (47 + mod(((job * 31) + (issue * 13)), 204))
        best = 64
        peak = 0
        page = 0
        do while (page < 64)
          if ((base_section(page) == section) .and. ((occupancy(page) + needed) <= 100) .and. (occupancy(page) >= peak)) then
            peak = occupancy(page)
            best = page
          end if
          page = (page + 1)
        end do
        if (best < 64) then
          occupancy(best) = (occupancy(best) + needed)
          revenue(section) = (revenue(section) + (needed * bid))
        else
          revenue(section) = (revenue(section) + (bid / 3))
        end if
        job = (job + 1)
      end do
      service = 0
      do while (service < 8)
        digest = mix(digest, revenue(service))
        service = (service + 1)
      end do
      issue = (issue + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
