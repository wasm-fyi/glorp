program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Finds strongly connected package dependency groups using iterative post-order traversal and a compressed transpose.

  integer function benchmark() result(result_value)
    integer :: inputs(0:2047)
    integer :: rev_start(0:512)
    integer :: reverse_next(0:512)
    integer :: reverse_edge(0:2047)
    integer :: visited(0:511)
    integer :: component_label(0:511)
    integer :: vertex_stack(0:511)
    integer :: edge_stack(0:511)
    integer :: finish_order(0:511)
    integer :: digest, repository, vertex, j, target, edge, slot, finished, root, depth, probe, group, size, smallest, limit, encoded
    digest = 17
    repository = 0
    do while (repository < 24)
      vertex = 0
      do while (vertex <= 512)
        rev_start(vertex) = 0
        vertex = (vertex + 1)
      end do
      vertex = 0
      do while (vertex < 512)
        visited(vertex) = 0
        component_label(vertex) = 0
        j = 0
        do while (j < 4)
          target = (((vertex / 32) * 32) + mod((((vertex * (j + 3)) + (j * 17)) + (repository * 11)), 32))
          if ((j == 3) .and. (vertex < 480) .and. (mod((vertex + repository), 19) == 0)) then
            target = (target + 32)
          end if
          inputs(((vertex * 4) + j)) = target
          rev_start((target + 1)) = (rev_start((target + 1)) + 1)
          j = (j + 1)
        end do
        vertex = (vertex + 1)
      end do
      vertex = 0
      do while (vertex < 512)
        rev_start((vertex + 1)) = (rev_start((vertex + 1)) + rev_start(vertex))
        reverse_next(vertex) = rev_start(vertex)
        vertex = (vertex + 1)
      end do
      edge = 0
      do while (edge < 2048)
        target = inputs(edge)
        slot = reverse_next(target)
        reverse_edge(slot) = (edge / 4)
        reverse_next(target) = (slot + 1)
        edge = (edge + 1)
      end do
      finished = 0
      root = 0
      do while (root < 512)
        if (visited(root) == 0) then
          visited(root) = 1
          vertex_stack(0) = root
          edge_stack(0) = 0
          depth = 1
          do while (depth > 0)
            vertex = vertex_stack((depth - 1))
            probe = edge_stack((depth - 1))
            if (probe == 4) then
              finish_order(finished) = vertex
              finished = (finished + 1)
              depth = (depth - 1)
            else
              edge_stack((depth - 1)) = (probe + 1)
              target = inputs(((vertex * 4) + probe))
              if (visited(target) == 0) then
                visited(target) = 1
                vertex_stack(depth) = target
                edge_stack(depth) = 0
                depth = (depth + 1)
              end if
            end if
          end do
        end if
        root = (root + 1)
      end do
      group = 1
      do while (finished > 0)
        finished = (finished - 1)
        root = finish_order(finished)
        if (component_label(root) == 0) then
          component_label(root) = group
          vertex_stack(0) = root
          depth = 1
          size = 0
          smallest = root
          do while (depth > 0)
            depth = (depth - 1)
            vertex = vertex_stack(depth)
            size = (size + 1)
            if (vertex < smallest) then
              smallest = vertex
            end if
            edge = rev_start(vertex)
            limit = rev_start((vertex + 1))
            do while (edge < limit)
              target = reverse_edge(edge)
              if (component_label(target) == 0) then
                component_label(target) = group
                vertex_stack(depth) = target
                depth = (depth + 1)
              end if
              edge = (edge + 1)
            end do
          end do
          component_label(smallest) = (512 + (size * 1024))
          group = (group + 1)
        end if
      end do
      vertex = 0
      do while (vertex < 512)
        if (component_label(vertex) > 512) then
          encoded = component_label(vertex)
          digest = mix(digest, vertex)
          digest = mix(digest, (encoded / 1024))
        end if
        vertex = (vertex + 1)
      end do
      repository = (repository + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
