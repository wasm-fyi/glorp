program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Stable sort, binary-search predecessor index, DP and optimal job reconstruction.

  integer function benchmark() result(result_value)
    integer :: start(0:383)
    integer :: finish(0:383)
    integer :: reward(0:383)
    integer :: prev(0:383)
    integer :: optimum(0:384)
    integer :: take(0:383)
    integer :: digest, calendar, i, s, e, w, j, lo, hi, mid, gain
    digest = 17
    calendar = 0
    do while (calendar < 60)
      i = 0
      do while (i < 384)
        s = mod((((i * 941) + ((i / 17) * 53)) + (calendar * 829)), 4096)
        e = ((s + mod(((i * i) + (calendar * 23)), 127)) + 1)
        w = (mod(((i * 127) + (calendar * mod(i, 19))), 281) + 1)
        j = i
        do while ((j > 0) .and. (finish((j - 1)) > e))
          finish(j) = finish((j - 1))
          reward(j) = reward((j - 1))
          start(j) = start((j - 1))
          j = (j - 1)
        end do
        finish(j) = e
        reward(j) = w
        start(j) = s
        i = (i + 1)
      end do
      optimum(0) = 0
      i = 0
      do while (i < 384)
        lo = 0
        hi = i
        do while (lo < hi)
          mid = ((lo + hi) / 2)
          if (finish(mid) <= start(i)) then
            lo = (mid + 1)
          else
            hi = mid
          end if
        end do
        prev(i) = lo
        gain = (reward(i) + optimum(lo))
        take(i) = 0
        optimum((i + 1)) = optimum(i)
        if (gain > optimum(i)) then
          take(i) = 1
          optimum((i + 1)) = gain
        end if
        i = (i + 1)
      end do
      i = 384
      digest = mix(digest, optimum(i))
      do while (i > 0)
        j = (i - 1)
        if (take(j) /= 0) then
          digest = mix(digest, start(j))
          digest = mix(digest, finish(j))
          i = prev(j)
        else
          i = j
        end if
      end do
      calendar = (calendar + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
