program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Build-side chaining and grouped fact/dimension aggregation with duplicate keys.

  integer function benchmark() result(result_value)
    integer :: heads(0:1023)
    integer :: links(0:3071)
    integer :: sku(0:3071)
    integer :: price(0:3071)
    integer :: totals(0:95)
    integer :: counts(0:95)
    integer :: digest, week, i, key, slot, quantity, record, region, group
    digest = 17
    week = 0
    do while (week < 18)
      i = 0
      do while (i < 1024)
        heads(i) = (-1)
        i = (i + 1)
      end do
      i = 0
      do while (i < 96)
        totals(i) = 0
        counts(i) = 0
        i = (i + 1)
      end do
      i = 0
      do while (i < 3072)
        key = mod((((i * 853) + ((i / 9) * 149)) + (week * 67)), 2707)
        slot = mod((key * 677), 1024)
        sku(i) = key
        price(i) = (mod(((i * 557) + (week * 17)), 1909) + 1)
        links(i) = heads(slot)
        heads(slot) = i
        i = (i + 1)
      end do
      i = 0
      do while (i < 8192)
        key = mod((((i * 619) + ((i / 21) * 411)) + (week * 107)), 3019)
        quantity = (mod((i * 17), 23) + 1)
        record = heads(mod((key * 677), 1024))
        region = mod((i / 63), 12)
        do while (record >= 0)
          if (sku(record) == key) then
            group = ((region * 8) + mod(((record * 11) + week), 8))
            totals(group) = (totals(group) + (price(record) * quantity))
            counts(group) = (counts(group) + 1)
          end if
          record = links(record)
        end do
        i = (i + 1)
      end do
      i = 0
      do while (i < 96)
        digest = mix(digest, totals(i))
        digest = mix(digest, counts(i))
        i = (i + 1)
      end do
      week = (week + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
