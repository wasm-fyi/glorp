program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Smooths per-depot dispatch demand under volume windows, short retry queues and hysteretic staffing limits.

  integer function benchmark() result(result_value)
    integer :: accepted(0:63)
    integer :: waits(0:63)
    integer :: active_staff(0:63)
    integer :: digest, cycle, depot, minute, inbound, waiting, shipped
    digest = 17
    cycle = 0
    do while (cycle < 33)
      depot = 0
      do while (depot < 64)
        accepted(depot) = 0
        waits(depot) = 0
        active_staff(depot) = 0
        depot = (depot + 1)
      end do
      minute = 0
      do while (minute < 360)
        depot = 0
        do while (depot < 64)
          inbound = mod((((31 * depot) + (29 * minute)) + ((minute / 17) * cycle)), 91)
          waiting = (waits(depot) + inbound)
          if ((waiting > 81) .and. (active_staff(depot) < 6)) then
            active_staff(depot) = (active_staff(depot) + 1)
          else if ((waiting < 29) .and. (active_staff(depot) > 0)) then
            active_staff(depot) = (active_staff(depot) - 1)
          end if
          shipped = ((14 + (active_staff(depot) * 6)) + mod(depot, 11))
          if (shipped > waiting) then
            shipped = waiting
          end if
          waits(depot) = (waiting - shipped)
          if (waits(depot) > 137) then
            waits(depot) = 137
          end if
          accepted(depot) = (accepted(depot) + shipped)
          depot = (depot + 1)
        end do
        minute = (minute + 1)
      end do
      depot = 0
      do while (depot < 64)
        digest = mix(digest, ((accepted(depot) + (91 * waits(depot))) + active_staff(depot)))
        depot = (depot + 1)
      end do
      cycle = (cycle + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
