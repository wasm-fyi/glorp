program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Schedules conflicting simulation constraints into independent update batches using greedy incidence coloring.

  integer function benchmark() result(result_value)
    integer :: incident(0:1535)
    integer :: incidence_next(0:3071)
    integer :: incidence_item(0:3071)
    integer :: forbidden(0:127)
    integer :: batch_color(0:1535)
    integer :: digest, scene, node_id, color, edge, first, second, side_id, item, prev, base
    digest = 17
    scene = 0
    do while (scene < 32)
      node_id = 0
      do while (node_id < 1536)
        incident(node_id) = 0
        node_id = (node_id + 1)
      end do
      color = 0
      do while (color < 128)
        forbidden(color) = 0
        color = (color + 1)
      end do
      edge = 0
      do while (edge < 1536)
        first = mod((((edge * 71) + ((edge / 11) * 47)) + (scene * 29)), 1536)
        second = mod(((first + 1) + mod(((edge * 31) + (scene * 17)), 53)), 1536)
        side_id = 0
        do while (side_id < 2)
          node_id = first
          if (side_id == 1) then
            node_id = second
          end if
          item = incident(node_id)
          do while (item > 0)
            prev = incidence_item((item - 1))
            color = batch_color(prev)
            forbidden(color) = (edge + 1)
            item = incidence_next((item - 1))
          end do
          side_id = (side_id + 1)
        end do
        color = 0
        do while (forbidden(color) == (edge + 1))
          color = (color + 1)
        end do
        batch_color(edge) = color
        base = (2 * edge)
        incidence_item(base) = edge
        incidence_item((base + 1)) = edge
        incidence_next(base) = incident(first)
        incidence_next((base + 1)) = incident(second)
        incident(first) = (base + 1)
        incident(second) = (base + 2)
        digest = mix(digest, color)
        edge = (edge + 1)
      end do
      scene = (scene + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
