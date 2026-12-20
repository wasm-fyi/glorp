program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Propagates ternary test patterns across combinational netlists and records changed outputs at successive vectors.

  integer function benchmark() result(result_value)
    integer :: node_a(0:767)
    integer :: node_b(0:767)
    integer :: gate_kind(0:767)
    integer :: levels(0:767)
    integer :: previous(0:767)
    integer :: digest, board, node_id, pattern, seed, i, j, a, b, op, value
    digest = 17
    board = 0
    do while (board < 24)
      node_id = 0
      do while (node_id < 768)
        previous(node_id) = 2
        if (node_id >= 32) then
          node_a(node_id) = mod((((node_id * 17) + ((node_id / 31) * 73)) + (board * 19)), node_id)
          node_b(node_id) = mod((((node_id * 71) + ((node_id / 17) * 31)) + (board * 43)), node_id)
          gate_kind(node_id) = mod(((node_id * 17) + (board * 13)), 5)
        end if
        node_id = (node_id + 1)
      end do
      pattern = 0
      do while (pattern < 96)
        node_id = 0
        do while (node_id < 32)
          seed = mod((((node_id * 13) + (pattern * (31 + mod(node_id, 7)))) + (board * 19)), 43)
          levels(node_id) = mod(seed, 2)
          if (seed < 7) then
            levels(node_id) = 2
          end if
          node_id = (node_id + 1)
        end do
        do while (node_id < 768)
          i = node_a(node_id)
          j = node_b(node_id)
          a = levels(i)
          b = levels(j)
          op = gate_kind(node_id)
          value = 2
          if (op == 0) then
            if ((a == 0) .or. (b == 0)) then
              value = 0
            else if ((a == 1) .and. (b == 1)) then
              value = 1
            end if
          else if (op == 1) then
            if ((a == 1) .or. (b == 1)) then
              value = 1
            else if ((a == 0) .and. (b == 0)) then
              value = 0
            end if
          else if (op == 2) then
            if ((a < 2) .and. (b < 2)) then
              value = mod((a + b), 2)
            end if
          else if (op == 3) then
            if (a < 2) then
              value = (1 - a)
            end if
          else
            if (a == b) then
              value = a
            end if
          end if
          levels(node_id) = value
          if ((node_id >= 704) .and. (value /= previous(node_id))) then
            digest = mix(digest, ((node_id * 3) + value))
          end if
          previous(node_id) = value
          node_id = (node_id + 1)
        end do
        digest = mix(digest, pattern)
        pattern = (pattern + 1)
      end do
      board = (board + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
