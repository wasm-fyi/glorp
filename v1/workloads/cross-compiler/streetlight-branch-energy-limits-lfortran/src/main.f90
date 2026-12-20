program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Runs neighborhood streetlight dimming with feeder caps, illumination constraints and temporally smoothed readings.

  integer function benchmark() result(result_value)
    integer :: electrical_load(0:127)
    integer :: illumination(0:127)
    integer :: dimming(0:127)
    integer :: digest, city, lamp, step_id, feeder, consumed, idx, need, power
    digest = 17
    city = 0
    do while (city < 26)
      lamp = 0
      do while (lamp < 128)
        electrical_load(lamp) = 0
        dimming(lamp) = 0
        lamp = (lamp + 1)
      end do
      step_id = 0
      do while (step_id < 217)
        lamp = 0
        do while (lamp < 128)
          illumination(lamp) = (36 + mod((((31 * lamp) + (13 * step_id)) + (79 * city)), 144))
          lamp = (lamp + 1)
        end do
        feeder = 0
        do while (feeder < 16)
          consumed = 0
          idx = 0
          do while (idx < 8)
            lamp = ((8 * feeder) + idx)
            need = ((illumination(lamp) + illumination(mod((lamp + 127), 128))) / 2)
            if ((need < 100) .and. (dimming(lamp) < 7) .and. (consumed < 182)) then
              dimming(lamp) = (dimming(lamp) + 1)
            else if (((need > 110) .or. (consumed > 194)) .and. (dimming(lamp) > 0)) then
              dimming(lamp) = (dimming(lamp) - 1)
            end if
            power = (3 + (5 * dimming(lamp)))
            electrical_load(lamp) = (((electrical_load(lamp) * 7) + (power * 16)) / 8)
            consumed = (consumed + power)
            idx = (idx + 1)
          end do
          feeder = (feeder + 1)
        end do
        step_id = (step_id + 1)
      end do
      lamp = 0
      do while (lamp < 128)
        digest = mix(digest, ((electrical_load(lamp) * 9) + dimming(lamp)))
        lamp = (lamp + 1)
      end do
      city = (city + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
