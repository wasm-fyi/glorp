program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Assigns transit baggage to neighboring carousels using bounded lot capacity and inter-terminal exchange.

  integer function benchmark() result(result_value)
    integer :: bags(0:84)
    integer :: exchanges(0:84)
    integer :: failures(0:84)
    integer :: digest, schedule, line_id, flight, candidate, load_size, exit_line
    digest = 17
    schedule = 0
    do while (schedule < 31)
      line_id = 0
      do while (line_id < 85)
        bags(line_id) = 0
        exchanges(line_id) = 0
        failures(line_id) = 0
        line_id = (line_id + 1)
      end do
      flight = 0
      do while (flight < 1910)
        line_id = mod((((17 * flight) + (5 * (flight / 13))) + (schedule * 11)), 85)
        candidate = mod((line_id + 23), 85)
        load_size = (7 + mod(((flight * 31) + (schedule * 13)), 147))
        if (((bags(line_id) + load_size) > 161) .and. ((bags(candidate) + load_size) <= 161)) then
          exchanges(line_id) = (exchanges(line_id) + load_size)
          line_id = candidate
        end if
        if ((bags(line_id) + load_size) > 161) then
          failures(line_id) = (failures(line_id) + load_size)
        else
          bags(line_id) = (bags(line_id) + load_size)
        end if
        if (mod(flight, 3) == 2) then
          exit_line = mod(((31 * flight) + schedule), 85)
          bags(exit_line) = (bags(exit_line) / 3)
        end if
        flight = (flight + 1)
      end do
      line_id = 0
      do while (line_id < 85)
        digest = mix(digest, ((bags(line_id) + (3 * exchanges(line_id))) + (11 * failures(line_id))))
        line_id = (line_id + 1)
      end do
      schedule = (schedule + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
