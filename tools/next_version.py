"""Print the next SmartScreen package version. Use --write to update it."""
import argparse
import json
from pathlib import Path
import re


def next_version(current):
    if not re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+', current):
        raise ValueError('expected a numeric major.minor.patch version')
    major, minor, patch = map(int, current.split('.'))
    # Project convention: 0.5.9 -> 0.6.0 and 0.9.0 -> 1.0.0.
    if minor >= 9:
        return f'{major + 1}.0.0'
    if patch >= 9:
        return f'{major}.{minor + 1}.0'
    return f'{major}.{minor}.{patch + 1}'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--write', action='store_true', help='update apelin-project.json')
    args = parser.parse_args()
    path = Path(__file__).resolve().parents[1] / 'apelin-project.json'
    project = json.loads(path.read_text(encoding='utf-8'))
    current = project['package']['version']
    following = next_version(current)
    if args.write:
        project['package']['version'] = following
        path.write_text(json.dumps(project, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    print(f'{current} -> {following}')


if __name__ == '__main__':
    main()
