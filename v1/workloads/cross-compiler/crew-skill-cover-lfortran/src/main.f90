program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Finds minimum-cost maintenance crews for required skill masks using snapshot dynamic programming.

  integer function benchmark() result(result_value)
    integer :: optimal(0:511)
    integer :: next_cost(0:511)
    integer :: merged_map(0:511)
    integer :: digest, project, subset, worker, skills, charge, stride, added, merged, quote, bit, bigger
    digest = 17
    project = 0
    do while (project < 48)
      subset = 0
      do while (subset < 512)
        optimal(subset) = 20000
        subset = (subset + 1)
      end do
      optimal(0) = 0
      worker = 0
      do while (worker < 57)
        skills = mod((((worker * 53) + (project * 31)) + ((worker / 11) * 173)), 512)
        charge = (31 + mod((((worker * 71) + (project * 13)) + ((worker / 5) * 19)), 877))
        subset = 0
        do while (subset < 512)
          next_cost(subset) = optimal(subset)
          subset = (subset + 1)
        end do
        merged_map(0) = skills
        stride = 1
        do while (stride < 512)
          added = 0
          if (mod((skills / stride), 2) == 0) then
            added = stride
          end if
          subset = 0
          do while (subset < stride)
            merged_map((subset + stride)) = (merged_map(subset) + added)
            subset = (subset + 1)
          end do
          stride = (stride * 2)
        end do
        subset = 0
        do while (subset < 512)
          merged = merged_map(subset)
          quote = (optimal(subset) + charge)
          if (quote < next_cost(merged)) then
            next_cost(merged) = quote
          end if
          subset = (subset + 1)
        end do
        subset = 0
        do while (subset < 512)
          optimal(subset) = next_cost(subset)
          subset = (subset + 1)
        end do
        worker = (worker + 1)
      end do
      bit = 1
      do while (bit < 512)
        subset = 0
        do while (subset < 512)
          if (mod((subset / bit), 2) == 0) then
            bigger = (subset + bit)
            if (optimal(bigger) < optimal(subset)) then
              optimal(subset) = optimal(bigger)
            end if
          end if
          subset = (subset + 1)
        end do
        bit = (bit * 2)
      end do
      subset = 0
      do while (subset < 512)
        digest = mix(digest, optimal(subset))
        subset = (subset + 1)
      end do
      project = (project + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
