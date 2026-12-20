program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Simulates priority train reservations across ordered track blocks with time based siding release and clearances.

  integer function benchmark() result(result_value)
    integer :: occupied_until(0:63)
    integer :: train_runs(0:95)
    integer :: reservation(0:95)
    integer :: digest, dispatch, block_id, train, start, time_slot, span, position
    digest = 17
    dispatch = 0
    do while (dispatch < 48)
      block_id = 0
      do while (block_id < 64)
        occupied_until(block_id) = 0
        block_id = (block_id + 1)
      end do
      train = 0
      do while (train < 96)
        train_runs(train) = mod(((train * 19) + (dispatch * 7)), 37)
        reservation(train) = (1 + mod(((train * 29) + (dispatch * 5)), 23))
        train = (train + 1)
      end do
      train = 0
      do while (train < 96)
        start = mod(((train * 23) + (dispatch * 11)), 61)
        time_slot = (train_runs(train) + (train / 7))
        span = (2 + mod(((train * 13) + dispatch), 17))
        position = 0
        do while (position < span)
          block_id = mod((start + (position * (1 + mod(train, 4)))), 64)
          if (occupied_until(block_id) > time_slot) then
            time_slot = occupied_until(block_id)
          end if
          time_slot = ((time_slot + 1) + mod(reservation(train), 4))
          occupied_until(block_id) = ((time_slot + 2) + reservation(train))
          position = (position + 1)
        end do
        digest = mix(digest, time_slot)
        train = (train + 1)
      end do
      block_id = 0
      do while (block_id < 64)
        digest = mix(digest, occupied_until(block_id))
        block_id = (block_id + 1)
      end do
      dispatch = (dispatch + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
