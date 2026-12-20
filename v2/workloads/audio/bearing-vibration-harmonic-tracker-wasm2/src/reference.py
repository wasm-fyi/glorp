def checksum(values):
    digest = 17
    for value in values:
        digest = (digest * 31 + value) % 16777213
    return digest


def vibration_bins():
    # The tones occupy exact integer DFT bins. The 190-unit nuisance tone
    # and bounded noise cannot overtake either primary component.
    for frame in range(144):
        shaft = 7 + (23 * frame + 17 * (frame // 11)) % 69
        mesh = 2 * shaft + 11 + frame % 17
        if frame % 3 == 1:
            yield mesh
            yield shaft
        else:
            yield shaft
            yield mesh


def equalized_samples():
    from collections import deque
    kernel = [3, 11, 17, 4, -5, -3, 1]
    history = deque([0] * len(kernel), maxlen=len(kernel))
    for block in range(192):
        for offset in range(256):
            sample = (47 * offset + 89 * block + (offset // 13) * (31 + block)) % 257 - 128
            history.appendleft(sample)
            yield sum(x * weight for x, weight in zip(history, kernel)) + 25000


def acoustic_delays():
    length = 512
    for frame in range(96):
        sample = 374761393 + frame * 3701
        reference = []
        for _ in range(length):
            sample = (sample * 1664525 + 1013904223) % 2**32
            reference.append((sample >> 25) - 64)
        direct = 9 + (67 * frame) % 191
        echo = direct + 9 + (13 * frame) % 71
        measured = [5 * reference[(index - direct) % length] + reference[(index - echo) % length]
                    for index in range(length)]
        # Maximize the exact dot product rather than running another FFT.
        yield max(range(length // 2),
                  key=lambda delay: sum(a * measured[(i + delay) % length] for i, a in enumerate(reference)))


if __name__ == "__main__":
    import json
    print(json.dumps([checksum(model()) for model in [vibration_bins, equalized_samples, acoustic_delays]]))
