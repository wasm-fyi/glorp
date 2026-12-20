program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Compresses bounded sensor residuals with block-adaptive Rice coding and verifies decoded samples.

  integer function benchmark() result(result_value)
    integer :: readings(0:1535)
    integer :: residuals(0:1535)
    integer :: packet(0:32767)
    integer :: digest, record_id, offset, previous, i, sample, delta, code, base, sum, divisor, prefix, remain, weight
    digest = 17
    record_id = 0
    do while (record_id < 24)
      offset = 0
      previous = 1024
      i = 0
      do while (i < 1536)
        sample = ((960 + ((i / 48) * 7)) + (mod(i, 48) * (1 + mod((record_id + (i / 193)), 5))))
        sample = (sample + mod(((i * 11) + (record_id * 31)), (3 + mod((i / 128), 17))))
        delta = (sample - previous)
        code = (2 * delta)
        if (delta < 0) then
          code = ((0 - (2 * delta)) - 1)
        end if
        readings(i) = sample
        residuals(i) = code
        previous = sample
        i = (i + 1)
      end do
      base = 0
      do while (base < 1536)
        sum = 0
        i = base
        do while (i < (base + 48))
          sum = (sum + residuals(i))
          i = (i + 1)
        end do
        divisor = 1
        do while ((divisor * 96) < sum)
          divisor = (divisor * 2)
        end do
        packet(offset) = divisor
        offset = (offset + 1)
        i = base
        do while (i < (base + 48))
          code = residuals(i)
          prefix = (code / divisor)
          do while (prefix > 0)
            packet(offset) = 0
            offset = (offset + 1)
            prefix = (prefix - 1)
          end do
          packet(offset) = 1
          offset = (offset + 1)
          remain = mod(code, divisor)
          weight = 1
          do while (weight < divisor)
            packet(offset) = mod((remain / weight), 2)
            offset = (offset + 1)
            weight = (weight * 2)
          end do
          i = (i + 1)
        end do
        base = (base + 48)
      end do
      digest = mix(digest, offset)
      previous = 1024
      offset = 0
      base = 0
      do while (base < 1536)
        divisor = packet(offset)
        offset = (offset + 1)
        i = base
        do while (i < (base + 48))
          code = 0
          do while (packet(offset) == 0)
            code = (code + divisor)
            offset = (offset + 1)
          end do
          offset = (offset + 1)
          weight = 1
          do while (weight < divisor)
            code = (code + (weight * packet(offset)))
            offset = (offset + 1)
            weight = (weight * 2)
          end do
          delta = (code / 2)
          if (mod(code, 2) > 0) then
            delta = ((0 - delta) - 1)
          end if
          previous = (previous + delta)
          digest = mix(digest, (previous + readings(i)))
          i = (i + 1)
        end do
        base = (base + 48)
      end do
      record_id = (record_id + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
