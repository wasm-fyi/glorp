program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Extracts nondominated capacity options across cost, latency and energy using an ordered dominance index.

  integer function benchmark() result(result_value)
    integer :: list_head(0:127)
    integer :: list_next(0:1024)
    integer :: latency(0:1024)
    integer :: energy(0:1024)
    integer :: min_energy(0:127)
    integer :: accepted(0:1024)
    integer :: digest, scenario, price, item, delay, watts, can_take, delay_cut, neighbor, friend_delay, friend_watts
    digest = 17
    scenario = 0
    do while (scenario < 38)
      price = 0
      do while (price < 128)
        list_head(price) = 0
        min_energy(price) = 256
        price = (price + 1)
      end do
      item = 1
      do while (item <= 1024)
        price = mod((((item * 47) + ((item / 19) * 31)) + (scenario * 53)), 128)
        latency(item) = mod((((item * 13) + ((item / 29) * 17)) + (scenario * 79)), 128)
        energy(item) = mod((((item * 37) + ((item / 11) * 13)) + (scenario * 43)), 256)
        list_next(item) = list_head(price)
        list_head(price) = item
        accepted(item) = 0
        item = (item + 1)
      end do
      price = 0
      do while (price < 128)
        item = list_head(price)
        do while (item > 0)
          delay = latency(item)
          watts = energy(item)
          can_take = 1
          delay_cut = 0
          do while (delay_cut <= delay)
            if (min_energy(delay_cut) <= watts) then
              can_take = 0
            end if
            delay_cut = (delay_cut + 1)
          end do
          neighbor = list_head(price)
          do while ((neighbor > 0) .and. (can_take > 0))
            friend_delay = latency(neighbor)
            friend_watts = energy(neighbor)
            if ((friend_delay <= delay) .and. (friend_watts <= watts)) then
              if ((friend_delay < delay) .or. (friend_watts < watts)) then
                can_take = 0
              end if
            end if
            neighbor = list_next(neighbor)
          end do
          accepted(item) = can_take
          item = list_next(item)
        end do
        item = list_head(price)
        do while (item > 0)
          delay = latency(item)
          watts = energy(item)
          if (watts < min_energy(delay)) then
            min_energy(delay) = watts
          end if
          item = list_next(item)
        end do
        price = (price + 1)
      end do
      item = 1
      do while (item <= 1024)
        if (accepted(item) == 1) then
          digest = mix(digest, item)
          digest = mix(digest, ((latency(item) * 256) + energy(item)))
        end if
        item = (item + 1)
      end do
      digest = mix(digest, scenario)
      scenario = (scenario + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
