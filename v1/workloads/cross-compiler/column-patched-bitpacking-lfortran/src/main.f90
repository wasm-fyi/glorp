program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Encodes narrow integer data pages with block bit widths and a sparse table of full-width exceptions.

  integer function benchmark() result(result_value)
    integer :: input_values(0:2047)
    integer :: full_width(0:32)
    integer :: packed_bytes(0:4095)
    integer :: patches(0:2047)
    integer :: patch_signatures(0:2047)
    integer :: digest, page, pos, value, block_id, used, total_width, write_index, accumulator, factor, index, width, power, more, spikes, sample, next_patch, read_index, width_index
    digest = 17
    page = 0
    do while (page < 32)
      pos = 0
      do while (pos < 2048)
        value = mod((((pos * 73) + (page * 97)) + ((pos / 31) * 191)), (31 + (29 * mod(((pos / 128) + page), 13))))
        if (mod(((pos * 31) + (page * 13)), 97) < 4) then
          value = ((value + 5300) + mod(((pos * 131) + (page * 173)), 32768))
        end if
        input_values(pos) = value
        pos = (pos + 1)
      end do
      block_id = 0
      used = 0
      total_width = 0
      write_index = 0
      accumulator = 0
      factor = 1
      do while (block_id < 32)
        index = (block_id * 64)
        width = 0
        power = 1
        more = 1
        do while (more > 0)
          spikes = 0
          sample = 0
          do while (sample < 64)
            if (input_values((index + sample)) >= power) then
              spikes = (spikes + 1)
            end if
            sample = (sample + 1)
          end do
          if (spikes <= 8) then
            more = 0
          else
            width = (width + 1)
            power = (power * 2)
          end if
        end do
        full_width(block_id) = power
        total_width = (total_width + (64 * width))
        sample = 0
        do while (sample < 64)
          value = input_values((index + sample))
          accumulator = (accumulator + (mod(value, power) * factor))
          factor = (factor * power)
          do while (factor >= 256)
            packed_bytes(write_index) = mod(accumulator, 256)
            accumulator = (accumulator / 256)
            factor = (factor / 256)
            write_index = (write_index + 1)
          end do
          if (value >= power) then
            patches(used) = value
            patch_signatures(used) = (index + sample)
            used = (used + 1)
          end if
          sample = (sample + 1)
        end do
        block_id = (block_id + 1)
      end do
      if (factor > 1) then
        packed_bytes(write_index) = accumulator
      end if
      digest = mix(digest, total_width)
      digest = mix(digest, used)
      pos = 0
      next_patch = 0
      read_index = 0
      accumulator = 0
      factor = 1
      do while (pos < 2048)
        width_index = (pos / 64)
        power = full_width(width_index)
        do while (factor < power)
          accumulator = (accumulator + (packed_bytes(read_index) * factor))
          factor = (factor * 256)
          read_index = (read_index + 1)
        end do
        value = mod(accumulator, power)
        accumulator = (accumulator / power)
        factor = (factor / power)
        if (next_patch < used) then
          if (patch_signatures(next_patch) == pos) then
            value = patches(next_patch)
            next_patch = (next_patch + 1)
          end if
        end if
        digest = mix(digest, value)
        pos = (pos + 1)
      end do
      page = (page + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
