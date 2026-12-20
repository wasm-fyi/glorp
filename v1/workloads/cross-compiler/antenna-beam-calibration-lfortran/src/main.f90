program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Solves twenty diagonally dominant calibration systems with fixed-point Gauss-Seidel sweeps and residual checks.

  integer function benchmark() result(result_value)
    integer :: estimate(0:287)
    integer :: target_signal(0:287)
    integer :: diagonal(0:287)
    integer :: digest, sweep_group, cell, pass_id, residual, coefficient
    digest = 17
    sweep_group = 0
    do while (sweep_group < 20)
      cell = 0
      do while (cell < 288)
        target_signal(cell) = (900 + mod((((cell * 193) + ((cell / 19) * 37)) + (sweep_group * 79)), 2800))
        diagonal(cell) = (15 + mod(((cell * 11) + sweep_group), 8))
        estimate(cell) = 0
        cell = (cell + 1)
      end do
      pass_id = 0
      do while (pass_id < 40)
        cell = 0
        do while (cell < 288)
          residual = (32 * target_signal(cell))
          if (mod(cell, 24) > 0) then
            residual = (residual + (2 * estimate((cell - 1))))
          end if
          if (mod(cell, 24) < 23) then
            residual = (residual + estimate((cell + 1)))
          end if
          if (cell >= 24) then
            residual = (residual + (3 * estimate((cell - 24))))
          end if
          if (cell < 264) then
            residual = (residual + (2 * estimate((cell + 24))))
          end if
          coefficient = diagonal(cell)
          estimate(cell) = (residual / coefficient)
          cell = (cell + 1)
        end do
        pass_id = (pass_id + 1)
      end do
      cell = 0
      do while (cell < 288)
        residual = (32 * target_signal(cell))
        if (mod(cell, 24) > 0) then
          residual = (residual + (2 * estimate((cell - 1))))
        end if
        if (mod(cell, 24) < 23) then
          residual = (residual + estimate((cell + 1)))
        end if
        if (cell >= 24) then
          residual = (residual + (3 * estimate((cell - 24))))
        end if
        if (cell < 264) then
          residual = (residual + (2 * estimate((cell + 24))))
        end if
        digest = mix(digest, estimate(cell))
        digest = mix(digest, ((residual - (diagonal(cell) * estimate(cell))) + 256))
        cell = (cell + 1)
      end do
      sweep_group = (sweep_group + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
