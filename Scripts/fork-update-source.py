#!/usr/bin/env python3
"""Add or replace a fork release in the personal Manic EMU SideStore source (sidestore branch).

Usage: fork-update-source.py --repo OWNER/REPO --version X.Y.Z --build N \
       --upstream-version X.Y.Z --tag fork-vX.Y.Z --ipa PATH --sha256 SHA --size BYTES
Reads apps.json from the sidestore branch with the GitHub contents API and writes it back
with one version entry (newest first, five kept).
"""
from pathlib import Path
import argparse
import base64
import json
import subprocess
import sys
from datetime import datetime, timezone


def gh(*args):
    return subprocess.check_output(['gh', 'api', *args], text=True)


def main():
    p = argparse.ArgumentParser()
    p.add_argument('--repo', required=True)
    p.add_argument('--version', required=True)
    p.add_argument('--build', required=True)
    p.add_argument('--upstream-version', required=True)
    p.add_argument('--tag', required=True)
    p.add_argument('--ipa', required=True)
    p.add_argument('--sha256', required=True)
    p.add_argument('--size', required=True, type=int)
    a = p.parse_args()
    path = 'apps.json'
    branch = 'sidestore'
    meta = json.loads(gh(f'repos/{a.repo}/contents/{path}?ref={branch}'))
    current = json.loads(base64.b64decode(meta['content']))
    app = current['apps'][0]
    app['name'] = 'Manic EMU'
    app['subtitle'] = 'All-in-one retro game emulator'
    app['developerName'] = 'sinesterrr (fork of Manic EMU)'
    app['localizedDescription'] = (
        'Personal fork of Manic EMU by sinesterrr with the Force iPhone rumble option: '
        'game rumble plays on the iPhone\'s Taptic Engine instead of a controller that '
        'reports haptics but has no vibration motors (e.g. GameSir X5 Lite).\n\n'
        f'Based on upstream Manic EMU v{a.upstream_version}.\n\n'
        'No games, BIOS or system files are included or downloaded. Use it only with '
        'legally obtained backups of games you own. Fork of github.com/Manic-EMU/ManicEMU '
        '(AGPL-3.0).')
    filename = Path(a.ipa).name
    date = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
    entry = {
        'version': a.version,
        'buildVersion': a.build,
        'date': date,
        'localizedDescription': (
            f'Fork build {a.version} (upstream {a.upstream_version})\n\n'
            '- Global setting: Force iPhone rumble (Settings > Advanced).\n'
            '- Game rumble plays on the iPhone Taptic Engine instead of a controller '
            'that reports haptics without motors (e.g. GameSir X5 Lite).\n'
            '- Based on Manic EMU upstream main.'),
        'downloadURL': f'https://github.com/{a.repo}/releases/download/{a.tag}/{filename}',
        'size': a.size,
        'sha256': a.sha256,
        'minOSVersion': '15.0',
    }
    versions = [v for v in app.get('versions', []) if v.get('version') != a.version]
    versions.insert(0, entry)
    app['versions'] = versions[:5]
    current['apps'][0] = app
    data = json.dumps(current, indent=2, ensure_ascii=False) + '\n'
    body = json.dumps({
        'message': f'chore: publish Manic EMU fork {a.version}',
        'content': base64.b64encode(data.encode()).decode(),
        'branch': branch,
        'sha': meta['sha'],
    })
    subprocess.run(['gh', 'api', '-X', 'PUT', f'repos/{a.repo}/contents/{path}', '--input', '-'],
                   input=body, text=True, check=True, stdout=subprocess.DEVNULL)
    print(f'updated {a.repo}@{branch}:{path} with {a.version} ({filename})')


if __name__ == '__main__':
    sys.exit(main())
