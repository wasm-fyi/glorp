program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Reassembles overlapping out-of-order byte ranges with contiguous delivery and duplicate tracking.

  integer function benchmark() result(result_value)
    integer :: received(0:4095)
    integer :: payload_bytes(0:4095)
    integer :: burst_order(0:255)
    integer :: digest, stream_id, pos, item, delivered, duplicates, fragment, base, size, local_pos, open_stream, flushed
    digest = 17
    stream_id = 0
    do while (stream_id < 32)
      pos = 0
      do while (pos < 4096)
        received(pos) = 0
        payload_bytes(pos) = 0
        pos = (pos + 1)
      end do
      item = 0
      do while (item < 256)
        burst_order(item) = mod(((73 * item) + (stream_id * 31)), 256)
        item = (item + 1)
      end do
      item = 0
      delivered = 0
      duplicates = 0
      do while (item < 256)
        fragment = burst_order(item)
        base = (fragment * 16)
        size = (16 + mod(((fragment * 17) + (stream_id * 13)), 27))
        if ((base + size) > 4096) then
          size = (4096 - base)
        end if
        local_pos = 0
        do while (local_pos < size)
          pos = (base + local_pos)
          if (received(pos) == 1) then
            duplicates = (duplicates + 1)
          else
            received(pos) = 1
            payload_bytes(pos) = mod((((pos * 193) + ((pos / 19) * 173)) + (stream_id * 13)), 251)
          end if
          local_pos = (local_pos + 1)
        end do
        open_stream = 1
        flushed = 0
        do while ((delivered < 4096) .and. (open_stream > 0))
          if (received(delivered) == 1) then
            digest = mix(digest, payload_bytes(delivered))
            delivered = (delivered + 1)
            flushed = (flushed + 1)
          else
            open_stream = 0
          end if
        end do
        digest = mix(digest, flushed)
        item = (item + 1)
      end do
      digest = mix(digest, delivered)
      digest = mix(digest, duplicates)
      stream_id = (stream_id + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
