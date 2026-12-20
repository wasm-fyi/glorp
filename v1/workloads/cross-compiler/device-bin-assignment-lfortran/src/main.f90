program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Solves minimum-cost device-to-dock assignment with successive shortest augmenting paths and dual potentials.

  integer function benchmark() result(result_value)
    integer :: cost_matrix(0:4224)
    integer :: row_potential(0:64)
    integer :: col_potential(0:64)
    integer :: assignment(0:64)
    integer :: predecessor(0:64)
    integer :: best_slack(0:64)
    integer :: visited(0:64)
    integer :: digest, shift_id, row, col, distance, congestion, cursor, searching, candidate_row, increment, next_cursor, reduced, assigned_row, previous_col, total
    digest = 17
    shift_id = 0
    do while (shift_id < 22)
      row = 0
      do while (row <= 64)
        assignment(row) = 0
        row_potential(row) = 0
        col_potential(row) = 0
        col = 1
        do while (col <= 64)
          distance = (row - col)
          congestion = mod((((row * 19) + (col * 31)) + (shift_id * 13)), 103)
          cost_matrix(((row * 65) + col)) = (((distance * distance) + congestion) + mod(((row * col) + shift_id), 127))
          col = (col + 1)
        end do
        row = (row + 1)
      end do
      row = 1
      do while (row <= 64)
        assignment(0) = row
        cursor = 0
        col = 0
        do while (col <= 64)
          visited(col) = 0
          best_slack(col) = 1000000
          col = (col + 1)
        end do
        searching = 1
        do while (searching > 0)
          visited(cursor) = 1
          candidate_row = assignment(cursor)
          increment = 1000000
          next_cursor = 0
          col = 1
          do while (col <= 64)
            if (visited(col) == 0) then
              reduced = ((cost_matrix(((candidate_row * 65) + col)) - row_potential(candidate_row)) - col_potential(col))
              if (reduced < best_slack(col)) then
                best_slack(col) = reduced
                predecessor(col) = cursor
              end if
              if (best_slack(col) < increment) then
                increment = best_slack(col)
                next_cursor = col
              end if
            end if
            col = (col + 1)
          end do
          col = 0
          do while (col <= 64)
            if (visited(col) > 0) then
              assigned_row = assignment(col)
              row_potential(assigned_row) = (row_potential(assigned_row) + increment)
              col_potential(col) = (col_potential(col) - increment)
            else
              best_slack(col) = (best_slack(col) - increment)
            end if
            col = (col + 1)
          end do
          cursor = next_cursor
          if (assignment(cursor) == 0) then
            searching = 0
          end if
        end do
        do while (cursor > 0)
          previous_col = predecessor(cursor)
          assignment(cursor) = assignment(previous_col)
          cursor = previous_col
        end do
        row = (row + 1)
      end do
      col = 1
      total = 0
      do while (col <= 64)
        row = assignment(col)
        total = (total + cost_matrix(((row * 65) + col)))
        col = (col + 1)
      end do
      digest = mix(digest, total)
      shift_id = (shift_id + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
