program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Reconciles three ordered catalog replicas using revision precedence, deletion tombstones and streamed checksums.

  integer function benchmark() result(result_value)
    integer :: keys(0:3071)
    integer :: clocks(0:3071)
    integer :: entries(0:3071)
    integer :: heads(0:2)
    integer :: digest, shard, replica, key, index, offset, pending, cursor, winning_clock, winning_value, reading
    digest = 17
    shard = 0
    do while (shard < 32)
      replica = 0
      do while (replica < 3)
        heads(replica) = 0
        key = 0
        index = 0
        do while (index < 1024)
          key = (key + mod((((index * 29) + (shard * 13)) + (replica * 7)), 4))
          offset = ((replica * 1024) + index)
          keys(offset) = key
          clocks(offset) = (1 + mod(((((key * 17) + (index * 37)) + (shard * 13)) + (replica * 23)), 213))
          entries(offset) = mod((((key * 13) + (index * 19)) + (replica * 31)), 107)
          if (mod(((key + (replica * 7)) + index), 11) == 0) then
            entries(offset) = 0
          end if
          index = (index + 1)
        end do
        replica = (replica + 1)
      end do
      pending = 1
      do while (pending > 0)
        key = 8192
        replica = 0
        do while (replica < 3)
          cursor = heads(replica)
          if (cursor < 1024) then
            offset = ((replica * 1024) + cursor)
            if (keys(offset) < key) then
              key = keys(offset)
            end if
          end if
          replica = (replica + 1)
        end do
        if (key == 8192) then
          pending = 0
        else
          winning_clock = 0
          winning_value = 0
          replica = 0
          do while (replica < 3)
            cursor = heads(replica)
            reading = 1
            do while ((cursor < 1024) .and. (reading > 0))
              offset = ((replica * 1024) + cursor)
              if (keys(offset) == key) then
                if (clocks(offset) >= winning_clock) then
                  winning_clock = clocks(offset)
                  winning_value = entries(offset)
                end if
                cursor = (cursor + 1)
              else
                reading = 0
              end if
            end do
            heads(replica) = cursor
            replica = (replica + 1)
          end do
          if (winning_value > 0) then
            digest = mix(digest, key)
            digest = mix(digest, ((winning_clock * 113) + winning_value))
          end if
        end if
      end do
      digest = mix(digest, shard)
      shard = (shard + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
