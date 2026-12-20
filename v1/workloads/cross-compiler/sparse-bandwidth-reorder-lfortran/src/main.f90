program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Reorders sparse mesh rows with degree-sorted breadth-first passes and measures the resulting matrix bandwidth.

  integer function benchmark() result(result_value)
    integer :: head_edge(0:383)
    integer :: edge_next(0:3071)
    integer :: target_node(0:3071)
    integer :: degrees(0:383)
    integer :: order_id(0:383)
    integer :: queue(0:383)
    integer :: candidates(0:383)
    integer :: digest, mesh_case, vertex, edge, side_no, destination, root, read_index, write_index, candidate_count, neighbor, position, key, sorting, previous_id, i, prior_width, reordered_width, distance_sum, old_delta, new_delta
    digest = 17
    mesh_case = 0
    do while (mesh_case < 24)
      vertex = 0
      do while (vertex < 384)
        head_edge(vertex) = 0
        degrees(vertex) = 0
        order_id(vertex) = (-1)
        vertex = (vertex + 1)
      end do
      edge = 0
      vertex = 0
      do while (vertex < 384)
        side_no = 0
        do while (side_no < 3)
          destination = mod(((vertex + 1) + mod((((vertex * (side_no + 7)) + (mesh_case * 13)) + (side_no * 17)), 79)), 384)
          if (side_no == 0) then
            destination = mod((vertex + 1), 384)
          end if
          target_node(edge) = destination
          edge_next(edge) = head_edge(vertex)
          head_edge(vertex) = (edge + 1)
          target_node((edge + 1)) = vertex
          edge_next((edge + 1)) = head_edge(destination)
          head_edge(destination) = (edge + 2)
          degrees(vertex) = (degrees(vertex) + 1)
          degrees(destination) = (degrees(destination) + 1)
          edge = (edge + 2)
          side_no = (side_no + 1)
        end do
        vertex = (vertex + 1)
      end do
      root = 0
      vertex = 1
      do while (vertex < 384)
        if (degrees(vertex) < degrees(root)) then
          root = vertex
        end if
        vertex = (vertex + 1)
      end do
      read_index = 0
      write_index = 1
      order_id(root) = 0
      queue(0) = root
      do while (read_index < write_index)
        vertex = queue(read_index)
        edge = head_edge(vertex)
        candidate_count = 0
        do while (edge > 0)
          neighbor = target_node((edge - 1))
          if (order_id(neighbor) < 0) then
            order_id(neighbor) = 0
            position = candidate_count
            key = ((degrees(neighbor) * 384) + neighbor)
            sorting = 1
            do while ((position > 0) .and. (sorting > 0))
              previous_id = candidates((position - 1))
              if (((degrees(previous_id) * 384) + previous_id) > key) then
                candidates(position) = previous_id
                position = (position - 1)
              else
                sorting = 0
              end if
            end do
            candidates(position) = neighbor
            candidate_count = (candidate_count + 1)
          end if
          edge = edge_next((edge - 1))
        end do
        i = 0
        do while (i < candidate_count)
          neighbor = candidates(i)
          order_id(neighbor) = write_index
          queue(write_index) = neighbor
          write_index = (write_index + 1)
          i = (i + 1)
        end do
        read_index = (read_index + 1)
      end do
      prior_width = 0
      reordered_width = 0
      distance_sum = 0
      vertex = 0
      do while (vertex < 384)
        edge = head_edge(vertex)
        do while (edge > 0)
          neighbor = target_node((edge - 1))
          old_delta = (vertex - neighbor)
          new_delta = (order_id(vertex) - order_id(neighbor))
          if (old_delta < 0) then
            old_delta = (0 - old_delta)
          end if
          if (new_delta < 0) then
            new_delta = (0 - new_delta)
          end if
          if (old_delta > prior_width) then
            prior_width = old_delta
          end if
          if (new_delta > reordered_width) then
            reordered_width = new_delta
          end if
          distance_sum = (distance_sum + new_delta)
          edge = edge_next((edge - 1))
        end do
        vertex = (vertex + 1)
      end do
      digest = mix(digest, prior_width)
      digest = mix(digest, reordered_width)
      digest = mix(digest, distance_sum)
      mesh_case = (mesh_case + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
