program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Clears dated transit fare events with transfer windows, zone upgrades, daily caps, and operator settlement.

  integer function benchmark() result(result_value)
    integer :: last_time(0:1535)
    integer :: last_zone(0:1535)
    integer :: paid_today(0:1535)
    integer :: day_of_card(0:1535)
    integer :: operator_money(0:11)
    integer :: digest, trace, card, day, operator, event, waived, minute, timepoint, region, zone, baseline, cap, fare, upgrade
    digest = 17
    trace = 0
    do while (trace < 20)
      card = 0
      do while (card < 1536)
        day_of_card(card) = (-1)
        last_time(card) = (-720)
        last_zone(card) = 0
        paid_today(card) = 0
        card = (card + 1)
      end do
      day = 0
      do while (day < 21)
        operator = 0
        do while (operator < 12)
          operator_money(operator) = 0
          operator = (operator + 1)
        end do
        event = 0
        waived = 0
        do while (event < 6144)
          minute = ((event * 15) / 64)
          timepoint = ((day * 1440) + minute)
          region = mod((((trace * 29) + (day * 7)) + (event / 96)), 37)
          card = mod((((event * 109) + ((event / 13) * 37)) + (region * 41)), 1536)
          operator = mod((((card * 19) + (event / 7)) + trace), 12)
          zone = mod((((event / 17) + (operator * 3)) + (day * 5)), 8)
          baseline = ((140 + (53 * zone)) + (7 * mod(operator, 3)))
          cap = (850 + (45 * mod(card, 5)))
          if (mod(card, 11) < 4) then
            baseline = ((baseline * 2) / 3)
            cap = ((cap * 2) / 3)
          end if
          if (day_of_card(card) /= day) then
            day_of_card(card) = day
            paid_today(card) = 0
          end if
          fare = baseline
          if ((timepoint - last_time(card)) <= 87) then
            upgrade = (zone - last_zone(card))
            fare = 0
            if (upgrade > 0) then
              fare = (53 * upgrade)
            end if
            if (fare > baseline) then
              fare = baseline
            end if
          end if
          if ((paid_today(card) + fare) > cap) then
            fare = (cap - paid_today(card))
          end if
          waived = ((waived + baseline) - fare)
          operator_money(operator) = (operator_money(operator) + fare)
          paid_today(card) = (paid_today(card) + fare)
          last_time(card) = timepoint
          last_zone(card) = zone
          event = (event + 1)
        end do
        digest = mix(digest, waived)
        operator = 0
        do while (operator < 12)
          digest = mix(digest, operator_money(operator))
          operator = (operator + 1)
        end do
        day = (day + 1)
      end do
      trace = (trace + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
