program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Aho-Corasick matching over symbol streams with inherited suffix matches.

  integer function symbol(word, offset, dictionary) result(result_value)
    integer :: word, offset, dictionary
    result_value = mod(((((word / (offset + 1)) * 37) + (mod(word, (offset + 3)) * 53)) + (offset * dictionary)), 16)
    return
  end function symbol

  integer function benchmark() result(result_value)
    integer :: edge(0:16383)
    integer :: fail(0:1023)
    integer :: output(0:1023)
    integer :: queue(0:1023)
    integer :: digest, dictionary, i, nodes, word, length, pos, state, key, read, written, node, slot, next, fallback, ch
    digest = 17
    dictionary = 0
    do while (dictionary < 16)
      i = 0
      do while (i < 16384)
        edge(i) = 0
        i = (i + 1)
      end do
      i = 0
      do while (i < 1024)
        fail(i) = 0
        output(i) = 0
        i = (i + 1)
      end do
      nodes = 1
      word = 0
      do while (word < 96)
        length = (2 + mod((word + dictionary), 8))
        pos = 0
        state = 0
        do while (pos < length)
          key = ((state * 16) + symbol(word, pos, dictionary))
          if (edge(key) == 0) then
            edge(key) = nodes
            nodes = (nodes + 1)
          end if
          state = edge(key)
          pos = (pos + 1)
        end do
        output(state) = ((output(state) + word) + 1)
        word = (word + 1)
      end do
      read = 0
      written = 0
      i = 0
      do while (i < 16)
        if (edge(i) /= 0) then
          queue(written) = edge(i)
          written = (written + 1)
        end if
        i = (i + 1)
      end do
      do while (read < written)
        node = queue(read)
        read = (read + 1)
        i = 0
        do while (i < 16)
          slot = ((node * 16) + i)
          next = edge(slot)
          fallback = edge(((fail(node) * 16) + i))
          if (next == 0) then
            edge(slot) = fallback
          else
            fail(next) = fallback
            output(next) = (output(next) + output(fallback))
            queue(written) = next
            written = (written + 1)
          end if
          i = (i + 1)
        end do
      end do
      state = 0
      i = 0
      do while (i < 16384)
        slot = mod(i, 29)
        word = mod((((i / 29) * 37) + (dictionary * 13)), 96)
        ch = mod((((i * 893) + ((i / 7) * 71)) / 13), 16)
        if (slot < (2 + mod((word + dictionary), 8))) then
          ch = symbol(word, slot, dictionary)
        end if
        state = edge(((state * 16) + ch))
        digest = mix(digest, output(state))
        i = (i + 1)
      end do
      dictionary = (dictionary + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
