program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Indexes deterministic gateway prefix tables and resolves destination addresses to the longest installed prefix.

  integer function benchmark() result(result_value)
    integer :: branch_zero(0:8191)
    integer :: branch_one(0:8191)
    integer :: gateway(0:8191)
    integer :: digest, zone, index, next_node, entry_id, address, length, cursor, power, depth, bit, child, query_id, selected, longest
    digest = 17
    zone = 0
    do while (zone < 32)
      index = 0
      do while (index < 8192)
        branch_zero(index) = 0
        branch_one(index) = 0
        gateway(index) = 0
        index = (index + 1)
      end do
      next_node = 2
      entry_id = 0
      do while (entry_id < 432)
        address = mod((((entry_id * 9337) + ((entry_id / 17) * 9871)) + (zone * 9677)), 65536)
        length = (3 + mod((((entry_id * 37) + ((entry_id / 23) * 19)) + (zone * 13)), 14))
        cursor = 1
        power = 32768
        depth = 0
        do while (depth < length)
          bit = mod((address / power), 2)
          child = branch_zero(cursor)
          if (bit == 1) then
            child = branch_one(cursor)
          end if
          if (child == 0) then
            child = next_node
            next_node = (next_node + 1)
            if (bit == 0) then
              branch_zero(cursor) = child
            else
              branch_one(cursor) = child
            end if
          end if
          cursor = child
          power = (power / 2)
          depth = (depth + 1)
        end do
        gateway(cursor) = (1 + mod(((entry_id * 113) + (zone * 71)), 251))
        entry_id = (entry_id + 1)
      end do
      query_id = 0
      do while (query_id < 3072)
        address = mod((((query_id * 9311) + ((query_id / 19) * 673)) + (zone * 397)), 65536)
        depth = 0
        cursor = 1
        power = 32768
        selected = 0
        longest = 0
        do while ((cursor > 0) .and. (depth < 16))
          bit = mod((address / power), 2)
          if (bit == 0) then
            cursor = branch_zero(cursor)
          else
            cursor = branch_one(cursor)
          end if
          depth = (depth + 1)
          if (cursor > 0) then
            if (gateway(cursor) > 0) then
              selected = gateway(cursor)
              longest = depth
            end if
          end if
          power = (power / 2)
        end do
        digest = mix(digest, ((selected * 32) + longest))
        query_id = (query_id + 1)
      end do
      zone = (zone + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
