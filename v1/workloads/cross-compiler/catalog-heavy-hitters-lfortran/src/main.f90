program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Detects heavy-selling catalog items with a bounded Misra-Gries candidate set and an exact reconciliation pass.

  integer function benchmark() result(result_value)
    integer :: keys(0:14)
    integer :: scores(0:14)
    integer :: exact(0:14)
    integer :: orders(0:19199)
    integer :: digest, market, slot, order, sku, channel, vacancy, match_slot, cutoff, emitted, winner, count
    digest = 17
    market = 0
    do while (market < 24)
      slot = 0
      do while (slot < 15)
        keys(slot) = 0
        scores(slot) = 0
        exact(slot) = 0
        slot = (slot + 1)
      end do
      order = 0
      do while (order < 19200)
        sku = mod((((order * 83) + ((order / 91) * 31)) + (market * 37)), 8192)
        channel = mod((((order * 31) + ((order / 41) * 9)) + (market * 11)), 89)
        if (channel < 35) then
          sku = mod(((market * 11) + (mod(channel, 3) * 79)), 8192)
        else if (channel < 51) then
          sku = mod(((market * 13) + (mod(channel, 5) * 7)), 8192)
        end if
        orders(order) = sku
        vacancy = 15
        match_slot = 15
        slot = 0
        do while (slot < 15)
          if ((scores(slot) == 0) .and. (vacancy == 15)) then
            vacancy = slot
          end if
          if ((scores(slot) > 0) .and. (keys(slot) == sku)) then
            match_slot = slot
          end if
          slot = (slot + 1)
        end do
        if (match_slot < 15) then
          scores(match_slot) = (scores(match_slot) + 1)
        else if (vacancy < 15) then
          scores(vacancy) = 1
          keys(vacancy) = sku
        else
          slot = 0
          do while (slot < 15)
            scores(slot) = (scores(slot) - 1)
            slot = (slot + 1)
          end do
        end if
        order = (order + 1)
      end do
      order = 0
      do while (order < 19200)
        slot = 0
        do while (slot < 15)
          if ((scores(slot) > 0) .and. (keys(slot) == orders(order))) then
            exact(slot) = (exact(slot) + 1)
          end if
          slot = (slot + 1)
        end do
        order = (order + 1)
      end do
      cutoff = 0
      emitted = 1
      do while (emitted > 0)
        winner = 8192
        count = 0
        slot = 0
        do while (slot < 15)
          if ((exact(slot) > 1200) .and. (keys(slot) >= cutoff) .and. (keys(slot) < winner)) then
            winner = keys(slot)
            count = exact(slot)
          end if
          slot = (slot + 1)
        end do
        if (winner < 8192) then
          digest = mix(digest, winner)
          digest = mix(digest, count)
          cutoff = (winner + 1)
        else
          emitted = 0
        end if
      end do
      digest = mix(digest, market)
      market = (market + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
