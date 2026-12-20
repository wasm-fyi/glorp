program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Builds a minimum-cost fiber network from bucketed survey links with path-compressed disjoint sets.

  integer function benchmark() result(result_value)
    integer :: head_weight(0:256)
    integer :: next_edge(0:3072)
    integer :: from_node(0:3072)
    integer :: to_node(0:3072)
    integer :: leader(0:511)
    integer :: size_group(0:511)
    integer :: digest, district, weight, node_id, edge, from_id, to_id, connected, total, a, b, prior, swap
    digest = 17
    district = 0
    do while (district < 24)
      weight = 0
      do while (weight < 257)
        head_weight(weight) = 0
        weight = (weight + 1)
      end do
      node_id = 0
      do while (node_id < 512)
        leader(node_id) = node_id
        size_group(node_id) = 1
        node_id = (node_id + 1)
      end do
      edge = 1
      do while (edge <= 3072)
        from_id = mod((((edge * 31) + ((edge / 19) * 71)) + (district * 43)), 512)
        to_id = mod(((from_id + 1) + mod(((edge * 173) + (district * 13)), 511)), 512)
        weight = (1 + mod((((edge * 97) + ((edge / 37) * 29)) + (district * 137)), 256))
        if (edge <= 512) then
          from_id = (edge - 1)
          to_id = mod(edge, 512)
        end if
        from_node(edge) = from_id
        to_node(edge) = to_id
        next_edge(edge) = head_weight(weight)
        head_weight(weight) = edge
        edge = (edge + 1)
      end do
      connected = 0
      total = 0
      weight = 1
      do while ((weight < 257) .and. (connected < 511))
        edge = head_weight(weight)
        do while ((edge > 0) .and. (connected < 511))
          a = from_node(edge)
          b = to_node(edge)
          do while (leader(a) /= a)
            prior = leader(a)
            leader(a) = leader(prior)
            a = leader(a)
          end do
          do while (leader(b) /= b)
            prior = leader(b)
            leader(b) = leader(prior)
            b = leader(b)
          end do
          if (a /= b) then
            if (size_group(a) < size_group(b)) then
              swap = a
              a = b
              b = swap
            end if
            leader(b) = a
            size_group(a) = (size_group(a) + size_group(b))
            connected = (connected + 1)
            total = (total + weight)
          end if
          edge = next_edge(edge)
        end do
        weight = (weight + 1)
      end do
      digest = mix(digest, total)
      digest = mix(digest, connected)
      district = (district + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
