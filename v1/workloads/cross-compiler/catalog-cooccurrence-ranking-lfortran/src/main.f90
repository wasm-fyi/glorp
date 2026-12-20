program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Builds an item co-occurrence index for basket data and selects top related items for each stocked product.

  integer function benchmark() result(result_value)
    integer :: cooccurrence(0:16383)
    integer :: basket(0:11)
    integer :: priority(0:127)
    integer :: digest, period, pos, transaction, count, item, family, first, next, second, sku, other, index, selected
    digest = 17
    period = 0
    do while (period < 22)
      pos = 0
      do while (pos < 16384)
        cooccurrence(pos) = 0
        pos = (pos + 1)
      end do
      transaction = 0
      do while (transaction < 640)
        count = (4 + mod(((transaction * 19) + (period * 31)), 9))
        item = 0
        do while (item < count)
          family = mod((((transaction * 71) + ((transaction / 17) * 13)) + (period * 41)), 16)
          basket(item) = ((family * 8) + mod((((transaction * (7 + item)) + ((item / 3) * 13)) + (period * 19)), 8))
          if (mod(item, 4) == 0) then
            basket(item) = mod((((transaction * 97) + (item * 71)) + (period * 19)), 128)
          end if
          item = (item + 1)
        end do
        item = 0
        do while (item < count)
          first = basket(item)
          next = (item + 1)
          do while (next < count)
            second = basket(next)
            if (first /= second) then
              pos = ((first * 128) + second)
              cooccurrence(pos) = (cooccurrence(pos) + 1)
              pos = ((second * 128) + first)
              cooccurrence(pos) = (cooccurrence(pos) + 1)
            end if
            next = (next + 1)
          end do
          item = (item + 1)
        end do
        transaction = (transaction + 1)
      end do
      sku = 0
      do while (sku < 128)
        other = 0
        do while (other < 128)
          priority(other) = cooccurrence(((sku * 128) + other))
          other = (other + 1)
        end do
        index = 0
        do while (index < 6)
          selected = 0
          other = 1
          do while (other < 128)
            if (priority(other) > priority(selected)) then
              selected = other
            end if
            other = (other + 1)
          end do
          digest = mix(digest, selected)
          digest = mix(digest, priority(selected))
          priority(selected) = (-1)
          index = (index + 1)
        end do
        sku = (sku + 1)
      end do
      period = (period + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
