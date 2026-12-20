program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Assigns pickup calls across an elevator bank using route direction, car readiness and empty-travel costs.

  integer function benchmark() result(result_value)
    integer :: floor_at(0:11)
    integer :: ready_at(0:11)
    integer :: trip_up(0:11)
    integer :: digest, shift, car, request, time_slot, from_floor, to_floor, upward, best, minimum, best_board, board, travel, cost, ride
    digest = 17
    shift = 0
    do while (shift < 37)
      car = 0
      do while (car < 12)
        ready_at(car) = 0
        trip_up(car) = 0
        car = (car + 1)
      end do
      car = 0
      do while (car < 12)
        floor_at(car) = mod(((car * 19) + shift), 46)
        car = (car + 1)
      end do
      request = 0
      do while (request < 950)
        time_slot = (request / 8)
        from_floor = mod((((request * 29) + (request / 11)) + (13 * shift)), 46)
        to_floor = mod((((request * 11) + (5 * (request / 7))) + shift), 46)
        upward = 0
        if (to_floor > from_floor) then
          upward = 1
        end if
        best = 0
        minimum = 1000000
        best_board = 0
        car = 0
        do while (car < 12)
          board = time_slot
          if (ready_at(car) > board) then
            board = ready_at(car)
          end if
          travel = (floor_at(car) - from_floor)
          if (travel < 0) then
            travel = (-travel)
          end if
          board = (board + travel)
          cost = ((board * 5) + (travel * 2))
          if (trip_up(car) /= upward) then
            cost = (cost + 11)
          end if
          if (cost < minimum) then
            minimum = cost
            best = car
            best_board = board
          end if
          car = (car + 1)
        end do
        ride = (to_floor - from_floor)
        if (ride < 0) then
          ride = (-ride)
        end if
        ready_at(best) = ((best_board + ride) + 3)
        floor_at(best) = to_floor
        trip_up(best) = upward
        digest = mix(digest, ((best_board - time_slot) + (73 * best)))
        request = (request + 1)
      end do
      shift = (shift + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
