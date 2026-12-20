program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Models refrigeration hysteresis and staggered defrost schedules for a series of rink compressor circuits.

  integer function benchmark() result(result_value)
    integer :: cooling(0:31)
    integer :: evaporator(0:31)
    integer :: defrost(0:31)
    integer :: digest, week, circuit, clock, draw, ambient
    digest = 17
    week = 0
    do while (week < 46)
      circuit = 0
      do while (circuit < 32)
        cooling(circuit) = 0
        defrost(circuit) = 0
        circuit = (circuit + 1)
      end do
      circuit = 0
      do while (circuit < 32)
        evaporator(circuit) = (190 + mod(((17 * circuit) + (week * 11)), 79))
        circuit = (circuit + 1)
      end do
      clock = 0
      do while (clock < 1320)
        draw = 0
        circuit = 0
        do while (circuit < 32)
          ambient = (1 + mod((((9 * (clock / 11)) + (week * 7)) + circuit), 7))
          if (mod((clock + (23 * circuit)), 137) == 0) then
            defrost(circuit) = (4 + mod(circuit, 7))
          end if
          if (defrost(circuit) > 0) then
            cooling(circuit) = 0
            defrost(circuit) = (defrost(circuit) - 1)
          else if (evaporator(circuit) > (211 + mod(circuit, 11))) then
            cooling(circuit) = 1
          else if (evaporator(circuit) < (174 + mod(circuit, 7))) then
            cooling(circuit) = 0
          end if
          evaporator(circuit) = ((evaporator(circuit) + ambient) - (cooling(circuit) * (5 + mod(circuit, 6))))
          draw = ((draw + (cooling(circuit) * (83 + circuit))) + (defrost(circuit) * 9))
          circuit = (circuit + 1)
        end do
        if (mod(clock, 13) == 12) then
          digest = mix(digest, draw)
        end if
        clock = (clock + 1)
      end do
      week = (week + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
