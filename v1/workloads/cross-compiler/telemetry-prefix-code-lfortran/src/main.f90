program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Builds a deterministic Huffman tree for telemetry symbols and traverses its emitted prefix codes.

  integer function benchmark() result(result_value)
    integer :: weights(0:127)
    integer :: parent_node(0:127)
    integer :: left_child(0:127)
    integer :: right_child(0:127)
    integer :: active(0:127)
    integer :: path_bits(0:63)
    integer :: symbols(0:1023)
    integer :: digest, segment, i, symbol, used, creating, root, first, second, first_cost, second_cost, cost, bit_count, depth, node_id, parent, branch
    digest = 17
    segment = 0
    do while (segment < 30)
      i = 0
      do while (i < 128)
        active(i) = 0
        weights(i) = 0
        parent_node(i) = 0
        i = (i + 1)
      end do
      i = 0
      do while (i < 1024)
        symbol = mod((((i * 71) + (segment * 17)) + ((i / 19) * 13)), 64)
        if (mod(i, 7) < 4) then
          symbol = mod((((i * 3) + (segment * 11)) + ((i / 13) * 17)), 19)
        end if
        symbols(i) = symbol
        weights(symbol) = (weights(symbol) + 1)
        active(symbol) = 1
        i = (i + 1)
      end do
      used = 64
      creating = 1
      root = 0
      do while (creating > 0)
        first = 128
        second = 128
        first_cost = 2048
        second_cost = 2048
        i = 0
        do while (i < used)
          if (active(i) == 1) then
            cost = weights(i)
            if (cost < first_cost) then
              second_cost = first_cost
              second = first
              first_cost = cost
              first = i
            else if (cost < second_cost) then
              second_cost = cost
              second = i
            end if
          end if
          i = (i + 1)
        end do
        if (second == 128) then
          creating = 0
          root = first
        else
          weights(used) = (first_cost + second_cost)
          parent_node(first) = used
          parent_node(second) = used
          left_child(used) = first
          right_child(used) = second
          active(first) = 0
          active(second) = 0
          active(used) = 1
          used = (used + 1)
        end if
      end do
      bit_count = 0
      i = 0
      do while (i < 1024)
        symbol = symbols(i)
        depth = 0
        node_id = symbol
        do while (node_id /= root)
          parent = parent_node(node_id)
          branch = 0
          if (right_child(parent) == node_id) then
            branch = 1
          end if
          path_bits(depth) = branch
          depth = (depth + 1)
          node_id = parent
        end do
        bit_count = (bit_count + depth)
        node_id = root
        do while (depth > 0)
          depth = (depth - 1)
          if (path_bits(depth) == 0) then
            node_id = left_child(node_id)
          else
            node_id = right_child(node_id)
          end if
        end do
        digest = mix(digest, node_id)
        i = (i + 1)
      end do
      digest = mix(digest, bit_count)
      segment = (segment + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
