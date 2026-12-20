program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Multiplies signed sensor calibration matrices in blocked order and folds row totals and extrema.

  integer function benchmark() result(result_value)
    integer :: left_map(0:3071)
    integer :: right_map(0:3071)
    integer :: product_map(0:2303)
    integer :: digest, run_id, pos, row, col, block_row, block_col, block_inner, value, inner, largest, accumulated
    digest = 17
    run_id = 0
    do while (run_id < 18)
      pos = 0
      do while (pos < 3072)
        row = (pos / 64)
        col = mod(pos, 64)
        left_map(pos) = (mod(((((47 * row) + (71 * col)) + (((row / 7) * (col / 11)) * 31)) + (run_id * 19)), 117) - 57)
        right_map(pos) = (mod(((((71 * row) + (31 * col)) + (((row / 9) * (col / 7)) * 19)) + (run_id * 31)), 117) - 57)
        pos = (pos + 1)
      end do
      pos = 0
      do while (pos < 2304)
        product_map(pos) = 0
        pos = (pos + 1)
      end do
      block_row = 0
      do while (block_row < 48)
        block_col = 0
        do while (block_col < 48)
          block_inner = 0
          do while (block_inner < 64)
            row = block_row
            do while (row < (block_row + 8))
              col = block_col
              do while (col < (block_col + 8))
                value = product_map(((row * 48) + col))
                inner = block_inner
                do while (inner < (block_inner + 8))
                  value = (value + (left_map(((row * 64) + inner)) * right_map(((col * 64) + inner))))
                  inner = (inner + 1)
                end do
                product_map(((row * 48) + col)) = value
                col = (col + 1)
              end do
              row = (row + 1)
            end do
            block_inner = (block_inner + 8)
          end do
          block_col = (block_col + 8)
        end do
        block_row = (block_row + 8)
      end do
      row = 0
      do while (row < 48)
        col = 0
        largest = 0
        accumulated = 0
        do while (col < 48)
          value = product_map(((row * 48) + col))
          accumulated = (accumulated + value)
          if (value < 0) then
            value = (0 - value)
          end if
          if (value > largest) then
            largest = value
          end if
          col = (col + 1)
        end do
        digest = mix(digest, largest)
        digest = mix(digest, (accumulated + 11000000))
        row = (row + 1)
      end do
      run_id = (run_id + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
