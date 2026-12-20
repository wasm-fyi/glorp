program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Locates shortest keyword-multiset windows in classified document blocks with streaming frequency updates.

  integer function benchmark() result(result_value)
    integer :: terms(0:2047)
    integer :: required(0:63)
    integer :: seen(0:63)
    integer :: digest, volume, pos, request, term, remaining, size, keyword, left, right, best, earliest, length
    digest = 17
    volume = 0
    do while (volume < 26)
      pos = 0
      do while (pos < 2048)
        terms(pos) = mod(((((pos * 23) + ((pos / 11) * 73)) + (volume * 19)) + ((pos / 91) * volume)), 64)
        pos = (pos + 1)
      end do
      request = 0
      do while (request < 80)
        term = 0
        do while (term < 64)
          required(term) = 0
          seen(term) = 0
          term = (term + 1)
        end do
        remaining = (5 + mod(request, 11))
        size = remaining
        keyword = 0
        do while (keyword < size)
          term = mod(((((request * 137) + (keyword * 71)) + ((keyword / 3) * 31)) + (volume * 97)), 64)
          required(term) = (required(term) + 1)
          keyword = (keyword + 1)
        end do
        left = 0
        right = 0
        best = 2049
        earliest = 2048
        do while (right < 2048)
          term = terms(right)
          if (seen(term) < required(term)) then
            remaining = (remaining - 1)
          end if
          seen(term) = (seen(term) + 1)
          do while (remaining == 0)
            length = ((right - left) + 1)
            if (length < best) then
              best = length
              earliest = left
            end if
            term = terms(left)
            seen(term) = (seen(term) - 1)
            if (seen(term) < required(term)) then
              remaining = (remaining + 1)
            end if
            left = (left + 1)
          end do
          right = (right + 1)
        end do
        digest = mix(digest, earliest)
        digest = mix(digest, best)
        request = (request + 1)
      end do
      volume = (volume + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
