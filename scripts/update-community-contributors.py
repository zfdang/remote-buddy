#!/usr/bin/env python3
"""Regenerate the community contributor list in both READMEs from GitHub issue/PR authors."""
import argparse
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parent.parent
PER_LINE = 6
START_MARKER = '<!-- contributors:start -->'
END_MARKER = '<!-- contributors:end -->'

# README file -> heading of the contributor section that holds the list.
SECTIONS = {
    'README.md': '## 社区贡献者（Community Contributors）',
    'README.en.md': '## Community Contributors',
}


def fetch_contributors(repo):
    """Return contributor logins ordered by their first issue/PR creation time."""
    owner = repo.split('/')[0].lower()
    result = subprocess.run(
        ['gh', 'api', f'repos/{repo}/issues?state=all&per_page=100', '--paginate',
         '--jq', '.[] | [.user.login, .created_at] | @tsv'],
        check=True, capture_output=True, text=True,
    )
    first_seen = {}
    for line in result.stdout.splitlines():
        fields = line.split('\t')
        if len(fields) != 2 or not fields[1]:
            continue
        login, created_at = fields
        lowered = login.lower()
        if owner in lowered or '[bot]' in lowered or lowered.endswith('bot'):
            continue
        if login not in first_seen or created_at < first_seen[login]:
            first_seen[login] = created_at
    return sorted(first_seen, key=lambda login: (first_seen[login], login.lower()))


def render_list(logins, per_line=PER_LINE):
    """Render an avatar + @id grid as a GitHub-compatible HTML table."""
    lines = ['<table align="center">']
    for i in range(0, len(logins), per_line):
        lines.append('  <tr>')
        for login in logins[i:i + per_line]:
            lines.append(
                f'    <td align="center" width="120">'
                f'<a href="https://github.com/{login}">'
                f'<img src="https://github.com/{login}.png?size=80" '
                f'width="56" height="56" alt="@{login}" style="border-radius:50%;" />'
                f'<br />@{login}</a></td>'
            )
        lines.append('  </tr>')
    lines.append('</table>')
    return lines


def replace_list(text, heading, new_lines):
    """Replace only the contributor grid inside the section; keep prose intact."""
    lines = text.splitlines(keepends=True)
    start = next(i for i, line in enumerate(lines) if line.strip() == heading)
    start_marker = next((i for i in range(start + 1, len(lines))
                         if lines[i].strip() == START_MARKER), None)
    end_marker = next((i for i in range(start + 1, len(lines))
                       if lines[i].strip() == END_MARKER), None)
    block = [line + '\n' for line in new_lines]
    if start_marker is not None and end_marker is not None and start_marker < end_marker:
        return ''.join(lines[:start_marker + 1] + block + lines[end_marker:])
    if start_marker is not None or end_marker is not None:
        raise ValueError(f'Incomplete contributor markers under {heading!r}')
    indexes = [i for i in range(start + 1, len(lines))
               if lines[i].lstrip().startswith('[@')]
    if not indexes:
        raise ValueError(f'No contributor list found under {heading!r}')
    # Migrate legacy plain-text list to the marked avatar grid.
    block = [START_MARKER + '\n'] + block + [END_MARKER + '\n']
    return ''.join(lines[:indexes[0]] + block + lines[indexes[-1] + 1:])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--repo', default='zfdang/remote-buddy',
                        help='GitHub repository in owner/name form')
    parser.add_argument('--print', dest='print_only', action='store_true',
                        help='Print the generated list instead of editing files')
    parser.add_argument('--check', action='store_true',
                        help='Exit non-zero if any README list is out of date')
    args = parser.parse_args()

    logins = fetch_contributors(args.repo)
    new_lines = render_list(logins)
    if args.print_only:
        print('\n'.join(new_lines))
        return

    stale = False
    for filename, heading in SECTIONS.items():
        path = ROOT / filename
        original = path.read_text(encoding='utf-8')
        updated = replace_list(original, heading, new_lines)
        if updated == original:
            print(f'{filename}: up to date ({len(logins)} contributors)')
            continue
        stale = True
        if args.check:
            print(f'{filename}: OUT OF DATE')
        else:
            path.write_text(updated, encoding='utf-8')
            print(f'{filename}: updated ({len(logins)} contributors)')
    if args.check and stale:
        sys.exit(1)


if __name__ == '__main__':
    main()
