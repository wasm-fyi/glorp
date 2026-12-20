program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Finds minimum shipping cost across spare-part package types with stock limits and demand bands.

  integer function benchmark() result(result_value)
    integer :: optimal(0:768)
    integer :: pending_cost(0:768)
    integer :: picks(0:3844)
    integer :: digest, center, demand, pack_kind, units, postage, stock, count, balance, best, best_count, proposed, index, candidate, chosen, min_cost, fee
    digest = 17
    center = 0
    do while (center < 28)
      demand = 0
      do while (demand <= 768)
        optimal(demand) = 999999
        demand = (demand + 1)
      end do
      optimal(0) = 0
      pack_kind = 0
      do while (pack_kind < 5)
        units = (11 + mod(((pack_kind * 23) + (center * 7)), 43))
        postage = ((units * (4 + pack_kind)) + mod(((center * 31) + (pack_kind * 19)), 53))
        stock = (6 + mod(((center * 17) + (pack_kind * 23)), 12))
        demand = 0
        do while (demand <= 768)
          count = 0
          balance = demand
          best = 999999
          best_count = 0
          do while ((balance >= 0) .and. (count <= stock))
            proposed = (optimal(balance) + (count * postage))
            if (proposed < best) then
              best = proposed
              best_count = count
            end if
            balance = (balance - units)
            count = (count + 1)
          end do
          pending_cost(demand) = best
          picks(((pack_kind * 769) + demand)) = best_count
          demand = (demand + 1)
        end do
        demand = 0
        do while (demand <= 768)
          optimal(demand) = pending_cost(demand)
          demand = (demand + 1)
        end do
        pack_kind = (pack_kind + 1)
      end do
      index = 0
      do while (index < 80)
        demand = (60 + mod(((index * 17) + (center * 13)), 654))
        candidate = demand
        chosen = demand
        min_cost = 999999
        do while (candidate <= (demand + 24))
          fee = (optimal(candidate) + (13 * (candidate - demand)))
          if (fee < min_cost) then
            min_cost = fee
            chosen = candidate
          end if
          candidate = (candidate + 1)
        end do
        digest = mix(digest, min_cost)
        digest = mix(digest, chosen)
        if (min_cost < 999999) then
          pack_kind = 5
          do while (pack_kind > 0)
            pack_kind = (pack_kind - 1)
            count = picks(((pack_kind * 769) + chosen))
            digest = mix(digest, count)
            units = (11 + mod(((pack_kind * 23) + (center * 7)), 43))
            chosen = (chosen - (count * units))
          end do
        end if
        index = (index + 1)
      end do
      center = (center + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
