program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Dispatches milling jobs across a rotating tool magazine and accounts for wear dependent tool retirement.

  integer function benchmark() result(result_value)
    integer :: wear(0:71)
    integer :: installed(0:71)
    integer :: renewals(0:11)
    integer :: digest, batch, tool, band, operation, cursor, service_time, depth, distance, found
    digest = 17
    batch = 0
    do while (batch < 34)
      tool = 0
      do while (tool < 72)
        wear(tool) = 0
        installed(tool) = 0
        tool = (tool + 1)
      end do
      band = 0
      do while (band < 12)
        renewals(band) = 0
        band = (band + 1)
      end do
      operation = 0
      cursor = mod(batch, 72)
      service_time = 0
      do while (operation < 2550)
        band = mod((((29 * operation) + (7 * (operation / 11))) + (5 * batch)), 12)
        depth = (2 + mod(((31 * operation) + (3 * batch)), 35))
        distance = 0
        found = 0
        do while ((distance < 72) .and. (found == 0))
          tool = mod((cursor + distance), 72)
          if (mod(tool, 12) == band) then
            if ((wear(tool) + depth) < 210) then
              wear(tool) = (wear(tool) + depth)
              installed(tool) = (installed(tool) + 1)
              cursor = tool
              service_time = ((service_time + distance) + depth)
              found = 1
            else
              wear(tool) = 0
              renewals(band) = (renewals(band) + 1)
              service_time = ((service_time + 23) + distance)
            end if
          end if
          distance = (distance + 1)
        end do
        operation = (operation + 1)
      end do
      band = 0
      do while (band < 12)
        digest = mix(digest, renewals(band))
        band = (band + 1)
      end do
      tool = 0
      do while (tool < 72)
        digest = mix(digest, (installed(tool) + wear(tool)))
        tool = (tool + 1)
      end do
      digest = mix(digest, service_time)
      batch = (batch + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
