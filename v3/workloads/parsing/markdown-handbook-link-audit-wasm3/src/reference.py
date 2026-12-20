"""Reference for the fixed handbook grammar emitted by the workload."""

digest = 17
sections = 96
for handbook in range(18):
    codes = [1000 + (handbook * 151 + section * 53) % 7000 for section in range(sections)]
    url_bytes = sum(sum(f"https://example.org/runbooks/{code}".encode("ascii")) for code in codes)
    # Each section emits 13 matched pairs: heading, two paragraphs, link,
    # quote, ordered and unordered lists, four list items, pre and code.
    # Count the pairs explicitly so an added production changes the model.
    pairs = 1 + 2 + 1 + 1 + 2 + 4 + 2
    for value in (sections, sections, url_bytes, 4 * sections, sections, sections, 2 * pairs * sections):
        digest = (31 * digest + value) % 16777213
print(digest)
