program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Reconciles order books through a call auction with volume, imbalance and midpoint tie-breaking.

  integer function benchmark() result(result_value)
    integer :: ask_at(0:255)
    integer :: bid_at(0:255)
    integer :: limit_price(0:1535)
    integer :: quantity(0:1535)
    integer :: side(0:1535)
    integer :: digest, auction, price, order, total_buy, direction, shares, open_sell, open_buy, best_count, imbalance, proximity, clearing, count, diff, distance, remaining_buy, remaining_sell, filled
    digest = 17
    auction = 0
    do while (auction < 32)
      price = 0
      do while (price < 256)
        ask_at(price) = 0
        bid_at(price) = 0
        price = (price + 1)
      end do
      order = 0
      total_buy = 0
      do while (order < 1536)
        direction = mod((((order * 37) + ((order / 17) * 31)) + (auction * 41)), 2)
        price = (60 + mod((((order * 59) + (((order / 37) * auction) * 73)) + (auction * 19)), 137))
        shares = (1 + mod((((order * 71) + (auction * 31)) + ((order / 13) * 37)), 105))
        limit_price(order) = price
        quantity(order) = shares
        side(order) = direction
        if (direction == 0) then
          ask_at(price) = (ask_at(price) + shares)
        else
          bid_at(price) = (bid_at(price) + shares)
          total_buy = (total_buy + shares)
        end if
        order = (order + 1)
      end do
      price = 0
      open_sell = 0
      open_buy = total_buy
      best_count = 0
      imbalance = 1000000
      proximity = 1000000
      clearing = 0
      do while (price < 256)
        open_sell = (open_sell + ask_at(price))
        count = open_sell
        if (open_buy < count) then
          count = open_buy
        end if
        diff = (open_buy - open_sell)
        if (diff < 0) then
          diff = (0 - diff)
        end if
        distance = (price - (119 + mod(auction, 16)))
        if (distance < 0) then
          distance = (0 - distance)
        end if
        if ((count > best_count) .or. ((count == best_count) .and. (diff < imbalance)) .or. ((count == best_count) .and. (diff == imbalance) .and. (distance < proximity))) then
          best_count = count
          imbalance = diff
          proximity = distance
          clearing = price
        end if
        open_buy = (open_buy - bid_at(price))
        price = (price + 1)
      end do
      digest = mix(digest, clearing)
      digest = mix(digest, best_count)
      remaining_buy = best_count
      remaining_sell = best_count
      order = 0
      do while (order < 1536)
        filled = 0
        shares = quantity(order)
        if ((side(order) == 0) .and. (limit_price(order) <= clearing)) then
          filled = remaining_sell
          if (shares < filled) then
            filled = shares
          end if
          remaining_sell = (remaining_sell - filled)
        end if
        if ((side(order) == 1) .and. (limit_price(order) >= clearing)) then
          filled = remaining_buy
          if (shares < filled) then
            filled = shares
          end if
          remaining_buy = (remaining_buy - filled)
        end if
        if (filled > 0) then
          digest = mix(digest, order)
          digest = mix(digest, filled)
        end if
        order = (order + 1)
      end do
      auction = (auction + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
