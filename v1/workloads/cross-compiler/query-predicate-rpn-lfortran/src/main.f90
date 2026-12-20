program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Interprets signed comparisons and nullable three-valued predicates over batched observation records.

  integer function benchmark() result(result_value)
    integer :: instructions(0:8)
    integer :: stack_state(0:8)
    integer :: digest, query_id, row, matches, nulls, index, depth, opcode, sample, missing, limit, value, left, right, observed
    digest = 17
    query_id = 0
    do while (query_id < 42)
      instructions(0) = 0
      instructions(1) = 1
      instructions(2) = (4 + mod(query_id, 2))
      instructions(3) = 2
      instructions(4) = 3
      instructions(5) = (5 - mod(query_id, 2))
      instructions(6) = (4 + mod((query_id / 2), 2))
      instructions(7) = 6
      instructions(8) = (6 + mod(query_id, 2))
      row = 0
      matches = 0
      nulls = 0
      do while (row < 4096)
        index = 0
        depth = 0
        do while (index < 9)
          opcode = instructions(index)
          if (opcode < 4) then
            sample = mod((((row * (53 + (opcode * 11))) + ((row / 19) * 17)) + (query_id * 23)), 251)
            missing = mod(((row * (31 + (opcode * 4))) + (query_id * 13)), 37)
            limit = (61 + mod(((query_id * 11) + (opcode * 31)), 119))
            value = 2
            if (missing > 4) then
              value = 0
              if (sample > limit) then
                value = 1
              end if
            end if
            stack_state(depth) = value
            depth = (depth + 1)
          else if (opcode < 6) then
            left = stack_state((depth - 2))
            right = stack_state((depth - 1))
            value = 2
            if (opcode == 4) then
              if ((left == 0) .or. (right == 0)) then
                value = 0
              else if ((left == 1) .and. (right == 1)) then
                value = 1
              end if
            else
              if ((left == 1) .or. (right == 1)) then
                value = 1
              else if ((left == 0) .and. (right == 0)) then
                value = 0
              end if
            end if
            depth = (depth - 1)
            stack_state((depth - 1)) = value
          else if (opcode == 6) then
            value = stack_state((depth - 1))
            if (value < 2) then
              stack_state((depth - 1)) = (1 - value)
            end if
          else
            value = stack_state((depth - 1))
            if (value == 2) then
              stack_state((depth - 1)) = 0
            end if
          end if
          observed = stack_state(0)
          if (index == 8) then
            if (observed == 1) then
              matches = (matches + 1)
              digest = mix(digest, row)
            else if (observed == 2) then
              nulls = (nulls + 1)
            end if
          end if
          index = (index + 1)
        end do
        row = (row + 1)
      end do
      digest = mix(digest, matches)
      digest = mix(digest, nulls)
      query_id = (query_id + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
