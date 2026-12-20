program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Applies sparse normal equations with row weights and regularization to successive reconstruction frames.

  integer function benchmark() result(result_value)
    integer :: column_index(0:5119)
    integer :: matrix_entry(0:5119)
    integer :: row_starts(0:640)
    integer :: projection(0:639)
    integer :: estimate(0:511)
    integer :: gradient(0:511)
    integer :: digest, frame, row, used, count, entry, column, iteration, end_row, s, corrected
    digest = 17
    frame = 0
    do while (frame < 18)
      row = 0
      used = 0
      do while (row < 640)
        row_starts(row) = used
        count = (2 + mod(((row * 19) + (frame * 11)), 7))
        entry = 0
        do while (entry < count)
          column_index(used) = mod((((row * 17) + ((entry * entry) * 23)) + (frame * 7)), 512)
          matrix_entry(used) = (1 + mod((((row * 13) + (entry * 29)) + frame), 11))
          used = (used + 1)
          entry = (entry + 1)
        end do
        projection(row) = 0
        row = (row + 1)
      end do
      row_starts(640) = used
      column = 0
      do while (column < 512)
        estimate(column) = mod(((column * 97) + (frame * 19)), 251)
        gradient(column) = 0
        column = (column + 1)
      end do
      iteration = 0
      do while (iteration < 24)
        row = 0
        do while (row < 640)
          entry = row_starts(row)
          end_row = row_starts((row + 1))
          s = 0
          do while (entry < end_row)
            column = column_index(entry)
            s = (s + (matrix_entry(entry) * estimate(column)))
            entry = (entry + 1)
          end do
          projection(row) = (s * (1 + mod(row, 5)))
          row = (row + 1)
        end do
        row = 0
        do while (row < 640)
          entry = row_starts(row)
          end_row = row_starts((row + 1))
          do while (entry < end_row)
            column = column_index(entry)
            gradient(column) = (gradient(column) + (matrix_entry(entry) * projection(row)))
            entry = (entry + 1)
          end do
          row = (row + 1)
        end do
        column = 0
        do while (column < 512)
          corrected = (gradient(column) + (97 * estimate(column)))
          estimate(column) = mod(((corrected / 37) + (column * 17)), 251)
          gradient(column) = 0
          column = (column + 1)
        end do
        iteration = (iteration + 1)
      end do
      column = 0
      do while (column < 512)
        digest = mix(digest, estimate(column))
        column = (column + 1)
      end do
      row = 0
      do while (row < 640)
        digest = mix(digest, projection(row))
        row = (row + 1)
      end do
      frame = (frame + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
