program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Uses a Fenwick histogram to track stock price percentiles during alternating batched restocks and markdowns.

  integer function benchmark() result(result_value)
    integer :: bin_counts(0:1024)
    integer :: inventory(0:3071)
    integer :: digest, region, pos, item, price, step, order, old_price, new_price, target, jump, candidate
    digest = 17
    region = 0
    do while (region < 14)
      pos = 0
      do while (pos < 1025)
        bin_counts(pos) = 0
        pos = (pos + 1)
      end do
      item = 0
      do while (item < 3072)
        price = (1 + mod((((item * 23) + ((item / 11) * 69)) + (region * 7)), 1024))
        inventory(item) = price
        pos = price
        do while (pos <= 1024)
          bin_counts(pos) = (bin_counts(pos) + 1)
          step = 1
          do while (mod((pos / step), 2) == 0)
            step = (step * 2)
          end do
          pos = (pos + step)
        end do
        item = (item + 1)
      end do
      order = 0
      do while (order < 3072)
        item = mod(((order * 19) + (region * 7)), 3072)
        old_price = inventory(item)
        new_price = (1 + mod((((old_price * 5) + (mod(order, 17) * 39)) + region), 1024))
        inventory(item) = new_price
        pos = old_price
        do while (pos <= 1024)
          bin_counts(pos) = (bin_counts(pos) - 1)
          step = 1
          do while (mod((pos / step), 2) == 0)
            step = (step * 2)
          end do
          pos = (pos + step)
        end do
        pos = new_price
        do while (pos <= 1024)
          bin_counts(pos) = (bin_counts(pos) + 1)
          step = 1
          do while (mod((pos / step), 2) == 0)
            step = (step * 2)
          end do
          pos = (pos + step)
        end do
        if (mod(order, 13) == 0) then
          target = (1 + mod(((order * 179) + (region * 7)), 3072))
          jump = 1024
          pos = 0
          do while (jump > 0)
            candidate = (pos + jump)
            if (candidate <= 1024) then
              if (bin_counts(candidate) < target) then
                target = (target - bin_counts(candidate))
                pos = candidate
              end if
            end if
            jump = (jump / 2)
          end do
          digest = mix(digest, (pos + 1))
        end if
        order = (order + 1)
      end do
      region = (region + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
