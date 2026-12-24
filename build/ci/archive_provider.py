#!/usr/bin/env python3
"""Archive the standalone compact Wine/NVK provider."""
from pathlib import Path
import sys
import tarfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from package_zink import archive_identity


def main():
    provider, output = Path(sys.argv[1]), Path(sys.argv[2])
    if output.exists():
        raise SystemExit('Archive already exists')
    with tarfile.open(output, 'w:gz', compresslevel=6) as archive:
        archive.add(provider, arcname='wine-provider', filter=archive_identity)
    print(output)


if __name__ == '__main__':
    main()
