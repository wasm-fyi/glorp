program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Advances a two-material heat exchanger with a conservative stencil, inlet conditions and buffered time steps.

  integer function benchmark() result(result_value)
    integer :: temperatures(0:2303)
    integer :: next_temperature(0:2303)
    integer :: conductivity(0:2303)
    integer :: digest, experiment, cell, x, y, tick, here, update, conduct
    digest = 17
    experiment = 0
    do while (experiment < 18)
      cell = 0
      do while (cell < 2304)
        x = mod(cell, 48)
        y = (cell / 48)
        temperatures(cell) = (1150 + mod((((x * 19) + (y * 31)) + (experiment * 37)), 630))
        conductivity(cell) = (1 + mod((((x / 7) * (y / 5)) + experiment), 4))
        cell = (cell + 1)
      end do
      tick = 0
      do while (tick < 32)
        cell = 0
        do while (cell < 2304)
          x = mod(cell, 48)
          y = (cell / 48)
          here = temperatures(cell)
          update = 0
          if (x > 0) then
            conduct = (conductivity(cell) + conductivity((cell - 1)))
            update = (update + (conduct * (temperatures((cell - 1)) - here)))
          else
            update = (update + (3 * (500 - here)))
          end if
          if (x < 47) then
            conduct = (conductivity(cell) + conductivity((cell + 1)))
            update = (update + (conduct * (temperatures((cell + 1)) - here)))
          else
            update = (update + (3 * (800 - here)))
          end if
          if (y > 0) then
            conduct = (conductivity(cell) + conductivity((cell - 48)))
            update = (update + (conduct * (temperatures((cell - 48)) - here)))
          else
            update = (update + (2 * ((3200 + mod(((tick * experiment) + (x * 31)), 440)) - here)))
          end if
          if (y < 47) then
            conduct = (conductivity(cell) + conductivity((cell + 48)))
            update = (update + (conduct * (temperatures((cell + 48)) - here)))
          else
            update = (update + (2 * ((2940 + mod(((x * experiment) + (tick * 17)), 390)) - here)))
          end if
          next_temperature(cell) = (here + (update / 40))
          cell = (cell + 1)
        end do
        cell = 0
        do while (cell < 2304)
          temperatures(cell) = next_temperature(cell)
          cell = (cell + 1)
        end do
        tick = (tick + 1)
      end do
      cell = 0
      do while (cell < 2304)
        digest = mix(digest, temperatures(cell))
        cell = (cell + 1)
      end do
      experiment = (experiment + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
