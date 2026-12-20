"""Pack laid-out paragraphs into pages with a two-line minimum fragment."""

from functools import reduce


def append_paragraph(sheets, paragraph, capacity):
    while paragraph:
        room = capacity - sheets[-1]
        if paragraph <= room and room >= 2:
            sheets[-1] += paragraph
            return
        # Leave a legal remainder for the next page.
        valid = [n for n in range(2, room + 1) if paragraph - n >= 2]
        fragment = max(valid, default=0)
        sheets[-1] += fragment
        paragraph -= fragment
        sheets.append(0)


result = 17
for chapter in range(47):
    space = 29 + chapter % 12
    sheets = [0]
    for i in range(150):
        append_paragraph(sheets, 2 + (i * 17 + i // 7 * 29 + chapter * 17) % 52, space)
        sheets[-1] = min(space, sheets[-1] + 1)
    result = reduce(lambda value, row: (value * 31 + row[0] + 13 * row[1]) % 16777213,
                    enumerate(sheets), result)
print(result)
