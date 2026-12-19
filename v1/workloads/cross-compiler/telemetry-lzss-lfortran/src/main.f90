program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Greedy LZSS over a 256-byte window with 4..31 byte overlapping matches.

  integer function benchmark() result(result_value)
    integer :: input(0:4095)
    integer :: output(0:4095)
    integer :: tokens(0:8191)
    integer :: digest, batch, i, channel, used, best, offset, distance, length, pos, token, left
    digest = 17
    batch = 0
    do while (batch < 10)
      i = 0
      do while (i < 4096)
        channel = mod((i / 19), 6)
        input(i) = mod((((mod(i, 19) * 59) + (channel * 41)) + batch), 251)
        if (mod(i, 277) < 11) then
          input(i) = mod(((i * 199) + (batch * 143)), 251)
        end if
        i = (i + 1)
      end do
      i = 0
      used = 0
      do while (i < 4096)
        best = 3
        offset = 0
        distance = 1
        do while ((distance <= 256) .and. (distance <= i))
          if (input((i - distance)) == input(i)) then
            length = 1
            do while ((length < 31) .and. ((i + length) < 4096) .and. (input(((i + length) - distance)) == input((i + length))))
              length = (length + 1)
            end do
            if (length > best) then
              best = length
              offset = distance
            end if
          end if
          distance = (distance + 1)
        end do
        if (offset == 0) then
          tokens(used) = input(i)
          used = (used + 1)
          i = (i + 1)
        else
          tokens(used) = (256 + best)
          tokens((used + 1)) = offset
          used = (used + 2)
          i = (i + best)
        end if
      end do
      pos = 0
      i = 0
      do while (i < used)
        token = tokens(i)
        digest = mix(digest, token)
        i = (i + 1)
        if (token < 256) then
          output(pos) = token
          pos = (pos + 1)
        else
          distance = tokens(i)
          digest = mix(digest, distance)
          i = (i + 1)
          left = (token - 256)
          do while (left > 0)
            output(pos) = output((pos - distance))
            pos = (pos + 1)
            left = (left - 1)
          end do
        end if
      end do
      if (pos /= 4096) then
        result_value = (-1)
        return
      end if
      i = 0
      do while (i < pos)
        if (output(i) /= input(i)) then
          result_value = (-1)
          return
        end if
        digest = mix(digest, output(i))
        i = (i + 1)
      end do
      batch = (batch + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
