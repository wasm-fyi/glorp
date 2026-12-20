program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Solves hot water delivery and return temperatures across a district ring with weather driven withdrawal.

  integer function benchmark() result(result_value)
    integer :: supply(0:191)
    integer :: return_water(0:191)
    integer :: demand(0:191)
    integer :: digest, weather, node, sweep, inlet, outlet
    digest = 17
    weather = 0
    do while (weather < 30)
      node = 0
      do while (node < 192)
        supply(node) = 0
        return_water(node) = 0
        node = (node + 1)
      end do
      node = 0
      do while (node < 192)
        supply(node) = (520 + mod(((13 * node) + (31 * weather)), 270))
        demand(node) = (8 + mod(((11 * node) + (5 * (weather / 3))), 83))
        node = (node + 1)
      end do
      sweep = 0
      do while (sweep < 22)
        node = 0
        do while (node < 192)
          inlet = supply(mod((node + 191), 192))
          outlet = ((((3 * supply(node)) + inlet) + (4 * (780 - demand(node)))) / 8)
          return_water(node) = (((3 * outlet) + return_water(mod((node + 1), 192))) / 4)
          supply(node) = outlet
          node = (node + 1)
        end do
        sweep = (sweep + 1)
      end do
      node = 0
      do while (node < 192)
        digest = mix(digest, ((supply(node) - return_water(node)) + 900))
        node = (node + 1)
      end do
      weather = (weather + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
