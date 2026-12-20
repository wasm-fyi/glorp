program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Replays tiled memory traffic through a four-way write-back cache with per-set tree pseudo-LRU.

  integer function benchmark() result(result_value)
    integer :: tags(0:255)
    integer :: dirty(0:255)
    integer :: ages(0:63)
    integer :: digest, trace_id, line, set_id, misses, flushes, request, row, col, address, block, tag, based, selected, way, state, root_bit, left_bit, right_bit
    digest = 17
    trace_id = 0
    do while (trace_id < 32)
      line = 0
      do while (line < 256)
        tags(line) = (-1)
        dirty(line) = 0
        line = (line + 1)
      end do
      set_id = 0
      do while (set_id < 64)
        ages(set_id) = 0
        set_id = (set_id + 1)
      end do
      misses = 0
      flushes = 0
      request = 0
      do while (request < 12288)
        row = (request / 192)
        col = mod(request, 192)
        address = ((((mod(row, 12) * 193) + ((col / 24) * 31)) + (trace_id * 17)) * 64)
        if (mod(col, 7) < 3) then
          address = (mod((((row * 97) + (col * 83)) + (trace_id * 61)), 4096) * 64)
        end if
        block = (address / 64)
        set_id = mod(block, 64)
        tag = (block / 64)
        based = (4 * set_id)
        selected = 4
        way = 0
        do while (way < 4)
          if (tags((based + way)) == tag) then
            selected = way
          end if
          way = (way + 1)
        end do
        state = ages(set_id)
        root_bit = mod(state, 2)
        left_bit = mod((state / 2), 2)
        right_bit = (state / 4)
        if (selected == 4) then
          misses = (misses + 1)
          selected = left_bit
          if (root_bit == 1) then
            selected = (2 + right_bit)
          end if
          way = 4
          do while (way > 0)
            way = (way - 1)
            if (tags((based + way)) < 0) then
              selected = way
            end if
          end do
          line = (based + selected)
          flushes = (flushes + dirty(line))
          tags(line) = tag
          dirty(line) = 0
        end if
        line = (based + selected)
        if (mod(((row + (3 * col)) + trace_id), 13) < 4) then
          dirty(line) = 1
        end if
        if (selected < 2) then
          root_bit = 1
          left_bit = (1 - selected)
        else
          root_bit = 0
          right_bit = (3 - selected)
        end if
        ages(set_id) = ((root_bit + (2 * left_bit)) + (4 * right_bit))
        if (mod(request, 199) == 0) then
          digest = mix(digest, misses)
          digest = mix(digest, flushes)
        end if
        request = (request + 1)
      end do
      digest = mix(digest, misses)
      digest = mix(digest, flushes)
      trace_id = (trace_id + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
