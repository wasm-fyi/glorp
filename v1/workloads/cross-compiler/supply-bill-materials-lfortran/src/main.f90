program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Expands dependent purchase demand through a multi-tier bill of materials with lot rounding and stock offsets.

  integer function benchmark() result(result_value)
    integer :: required(0:511)
    integer :: stock(0:511)
    integer :: ordered(0:511)
    integer :: digest, forecast, item, missing, lot, amount, requirement, count, component_id, units, projected
    digest = 17
    forecast = 0
    do while (forecast < 40)
      item = 0
      do while (item < 512)
        required(item) = 0
        if (item > 463) then
          required(item) = (20 + mod(((item * 71) + (forecast * 31)), 127))
        end if
        stock(item) = mod((((item * 31) + ((item / 19) * 17)) + (forecast * 43)), 93)
        ordered(item) = 0
        item = (item + 1)
      end do
      item = 512
      do while (item > 0)
        item = (item - 1)
        missing = (required(item) - stock(item))
        if (missing > 0) then
          lot = (3 + mod(((item * 13) + (forecast * 11)), 41))
          amount = ((((missing + lot) - 1) / lot) * lot)
          ordered(item) = mod(amount, 1000003)
          if (item > 0) then
            requirement = 0
            count = (1 + mod(((item * 97) + (forecast * 31)), 5))
            do while (requirement < count)
              component_id = mod((((item * (17 + (requirement * 31))) + (forecast * 19)) + ((item / 11) * 7)), item)
              units = (1 + mod((((item * 31) + (requirement * 7)) + forecast), 5))
              projected = (required(component_id) + (amount * units))
              if (projected > 8000000) then
                projected = 8000000
              end if
              required(component_id) = projected
              requirement = (requirement + 1)
            end do
          end if
        end if
      end do
      item = 0
      do while (item < 512)
        digest = mix(digest, ordered(item))
        item = (item + 1)
      end do
      forecast = (forecast + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
