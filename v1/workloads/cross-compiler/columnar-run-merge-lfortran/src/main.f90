program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Merges independently sorted log runs with a stable tournament tree and aggregates equal timestamp buckets.

  integer function benchmark() result(result_value)
    integer :: run_key(0:4095)
    integer :: run_amount(0:4095)
    integer :: cursors(0:15)
    integer :: winners(0:31)
    integer :: digest, day, run_id, timestamp, index, offset, node_id, left, right, candidate, last_key, quantity, input_count, cursor, key, left_key, right_key, front
    digest = 17
    day = 0
    do while (day < 24)
      run_id = 0
      do while (run_id < 16)
        timestamp = mod(((run_id * 19) + (day * 13)), 59)
        index = 0
        do while (index < 256)
          timestamp = (timestamp + mod(((((run_id * 37) + (index * 97)) + (day * 71)) + ((index / 19) * 13)), 9))
          offset = ((run_id * 256) + index)
          run_key(offset) = timestamp
          run_amount(offset) = (mod((((run_id * 19) + (index * 23)) + (day * 17)), 101) + 1)
          index = (index + 1)
        end do
        cursors(run_id) = 0
        winners((16 + run_id)) = run_id
        run_id = (run_id + 1)
      end do
      node_id = 15
      do while (node_id > 0)
        left = winners((2 * node_id))
        right = winners(((2 * node_id) + 1))
        candidate = right
        if (run_key((256 * left)) <= run_key((256 * right))) then
          candidate = left
        end if
        winners(node_id) = candidate
        node_id = (node_id - 1)
      end do
      last_key = 16384
      quantity = 0
      input_count = 0
      do while (input_count < 4096)
        run_id = winners(1)
        cursor = cursors(run_id)
        offset = ((run_id * 256) + cursor)
        key = run_key(offset)
        if (key /= last_key) then
          if (quantity > 0) then
            digest = mix(digest, last_key)
            digest = mix(digest, quantity)
          end if
          last_key = key
          quantity = 0
        end if
        quantity = (quantity + run_amount(offset))
        digest = mix(digest, run_id)
        cursors(run_id) = (cursor + 1)
        node_id = ((16 + run_id) / 2)
        do while (node_id > 0)
          left = winners((2 * node_id))
          right = winners(((2 * node_id) + 1))
          left_key = 16384
          right_key = 16384
          front = cursors(left)
          if (front < 256) then
            left_key = run_key(((256 * left) + front))
          end if
          front = cursors(right)
          if (front < 256) then
            right_key = run_key(((256 * right) + front))
          end if
          candidate = right
          if (left_key <= right_key) then
            candidate = left
          end if
          winners(node_id) = candidate
          node_id = (node_id / 2)
        end do
        input_count = (input_count + 1)
      end do
      digest = mix(digest, last_key)
      digest = mix(digest, quantity)
      day = (day + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
