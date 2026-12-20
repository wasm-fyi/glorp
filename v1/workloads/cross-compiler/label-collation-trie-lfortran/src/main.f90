program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Builds a counted radix trie for inventory label collation and answers observed-prefix queries.

  integer function benchmark() result(result_value)
    integer :: children(0:131071)
    integer :: counts(0:8191)
    integer :: letters(0:14)
    integer :: digest, depot, pos, item, next_node, length, symbol, node_id, edge, child
    digest = 17
    depot = 0
    do while (depot < 12)
      pos = 0
      do while (pos < 131072)
        children(pos) = 0
        pos = (pos + 1)
      end do
      item = 0
      next_node = 1
      do while (item < 512)
        length = (5 + mod(((item * 17) + depot), 8))
        pos = 0
        do while (pos < length)
          symbol = mod((((((item / 11) * (pos + 7)) * 13) + (item * (19 + pos))) + (depot * 5)), 16)
          if (pos < 3) then
            symbol = mod((((item / 19) * (pos + 7)) + (depot * 3)), 16)
          end if
          letters(pos) = symbol
          pos = (pos + 1)
        end do
        node_id = 0
        pos = 0
        do while (pos < length)
          edge = ((node_id * 16) + letters(pos))
          child = children(edge)
          if (child == 0) then
            child = next_node
            next_node = (next_node + 1)
            children(edge) = child
            counts(child) = 0
          end if
          counts(child) = (counts(child) + 1)
          node_id = child
          pos = (pos + 1)
        end do
        node_id = 0
        pos = 0
        do while (pos < (length - 2))
          node_id = children(((node_id * 16) + letters(pos)))
          digest = mix(digest, counts(node_id))
          pos = (pos + 1)
        end do
        item = (item + 1)
      end do
      digest = mix(digest, next_node)
      depot = (depot + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
