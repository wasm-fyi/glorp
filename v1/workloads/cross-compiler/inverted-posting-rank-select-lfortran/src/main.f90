program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Updates an inverted posting bitmap and answers offset ranks and selected document positions.

  integer function benchmark() result(result_value)
    integer :: posting(0:6143)
    integer :: block_count(0:95)
    integer :: digest, index_id, group, total, local_pos, doc, match_id, query_id, difference, wanted, advancing, earlier, rank, cursor
    digest = 17
    index_id = 0
    do while (index_id < 32)
      group = 0
      total = 0
      do while (group < 96)
        block_count(group) = 0
        local_pos = 0
        do while (local_pos < 64)
          doc = ((group * 64) + local_pos)
          match_id = 0
          if (mod((((doc * 83) + ((doc / 17) * 193)) + (index_id * 71)), 109) < 37) then
            match_id = 1
          end if
          posting(doc) = match_id
          block_count(group) = (block_count(group) + match_id)
          total = (total + match_id)
          local_pos = (local_pos + 1)
        end do
        group = (group + 1)
      end do
      query_id = 0
      do while (query_id < 3072)
        doc = mod((((query_id * 193) + ((query_id / 71) * 83)) + (index_id * 137)), 6144)
        group = (doc / 64)
        if (mod(query_id, 4) == 1) then
          difference = (1 - (2 * posting(doc)))
          posting(doc) = (1 - posting(doc))
          block_count(group) = (block_count(group) + difference)
          total = (total + difference)
        else if (mod(query_id, 4) == 2) then
          wanted = (1 + mod(((query_id * 181) + (index_id * 173)), total))
          group = 0
          advancing = 1
          do while (advancing > 0)
            if (wanted > block_count(group)) then
              wanted = (wanted - block_count(group))
              group = (group + 1)
            else
              advancing = 0
            end if
          end do
          doc = (group * 64)
          do while (wanted > 0)
            wanted = (wanted - posting(doc))
            doc = (doc + 1)
          end do
          digest = mix(digest, (doc - 1))
        else
          earlier = 0
          rank = 0
          do while (earlier < group)
            rank = (rank + block_count(earlier))
            earlier = (earlier + 1)
          end do
          cursor = (group * 64)
          do while (cursor < doc)
            rank = (rank + posting(cursor))
            cursor = (cursor + 1)
          end do
          digest = mix(digest, rank)
        end if
        query_id = (query_id + 1)
      end do
      digest = mix(digest, total)
      index_id = (index_id + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
