program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Resolves bounded municipal pipe throughput with residual augmenting paths and saturated outlet accounting.

  integer function benchmark() result(result_value)
    integer :: residual(0:2303)
    integer :: queue(0:47)
    integer :: parent_node(0:47)
    integer :: digest, network, i, node_id, target, total, searching, read_index, write_index, water, from_id, capacity, forward_index, reverse_index
    digest = 17
    network = 0
    do while (network < 25)
      i = 0
      do while (i < 2304)
        residual(i) = 0
        i = (i + 1)
      end do
      node_id = 1
      do while (node_id < 47)
        if (node_id < 13) then
          residual(node_id) = (6 + mod(((node_id * 19) + (network * 23)), 37))
        end if
        if (node_id > 34) then
          residual(((node_id * 48) + 47)) = (9 + mod(((node_id * 43) + (network * 11)), 29))
        end if
        target = (node_id + 1)
        do while (target < 47)
          if ((mod((((node_id * 31) + (target * 19)) + (network * 11)), 83) < 11) .or. (target == (node_id + 1))) then
            residual(((node_id * 48) + target)) = (1 + mod((((node_id * 13) + (target * 29)) + (network * 37)), 24))
          end if
          target = (target + 1)
        end do
        node_id = (node_id + 1)
      end do
      total = 0
      searching = 1
      do while (searching > 0)
        i = 0
        do while (i < 48)
          parent_node(i) = (-1)
          i = (i + 1)
        end do
        parent_node(0) = 0
        queue(0) = 0
        read_index = 0
        write_index = 1
        do while ((read_index < write_index) .and. (parent_node(47) < 0))
          node_id = queue(read_index)
          target = 0
          do while (target < 48)
            if ((parent_node(target) < 0) .and. (residual(((node_id * 48) + target)) > 0)) then
              parent_node(target) = node_id
              queue(write_index) = target
              write_index = (write_index + 1)
            end if
            target = (target + 1)
          end do
          read_index = (read_index + 1)
        end do
        if (parent_node(47) < 0) then
          searching = 0
        else
          water = 1000
          node_id = 47
          do while (node_id > 0)
            from_id = parent_node(node_id)
            capacity = residual(((from_id * 48) + node_id))
            if (capacity < water) then
              water = capacity
            end if
            node_id = from_id
          end do
          node_id = 47
          do while (node_id > 0)
            from_id = parent_node(node_id)
            forward_index = ((from_id * 48) + node_id)
            reverse_index = ((node_id * 48) + from_id)
            residual(forward_index) = (residual(forward_index) - water)
            residual(reverse_index) = (residual(reverse_index) + water)
            node_id = from_id
          end do
          total = (total + water)
        end if
      end do
      digest = mix(digest, total)
      network = (network + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
