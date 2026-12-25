#!/usr/bin/env python3
"""Compare a generated CGL dispatch map with the previous release."""
import json
from pathlib import Path
import sys

FIELDS = ('slots', 'aliases', 'capabilities', 'excluded', 'registry_sha256')


def differences(previous, current):
    result = []
    for field in FIELDS:
        old, new = previous.get(field), current.get(field)
        if old == new:
            continue
        if isinstance(old, dict) and isinstance(new, dict):
            names = sorted(name for name in old.keys() | new.keys() if old.get(name) != new.get(name))
            result.append(f'{field}: {len(names)} entries differ, for example ' + ', '.join(names[:10]))
        else:
            result.append(f'{field}: {old} became {new}')
    return result


def main():
    previous, current = (json.loads(Path(name).read_text()) for name in sys.argv[1:3])
    found = differences(previous, current)
    if found:
        raise SystemExit('STOP: the CGL dispatch differs from the previous release:\n' + '\n'.join(found))
    print(f'CGL dispatch matches the previous release: {len(current["slots"])} slots')


if __name__ == '__main__':
    main()
