"""Check local clients and an existing RdpCheck marker beside the script."""
import argparse
import json
import shutil
from pathlib import Path

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--prepare', action='store_true', help='create RdpCheck folder here with one harmless marker')
parser.add_argument('--mounted-folder', type=Path, help='already mounted authorized test folder')
args = parser.parse_args()
report = {'clientsOnPath': {n: bool(shutil.which(n)) for n in ('xfreerdp3','xfreerdp','remmina')}, 'marker':'not-requested'}
if args.prepare:
    folder = Path(__file__).resolve().parent / 'RdpCheck'
    try:
        folder.mkdir(mode=0o700)
        with (folder / 'check-v1.txt').open('x', encoding='ascii') as out:
            out.write('RDP-CHECK-1')
        report['marker']='created'
    except FileExistsError:
        report['marker']='exists'
    except OSError:
        report['marker']='failed'
report['mountedFolder'] = 'not-requested'
if args.mounted_folder is None:
    args.mounted_folder = Path(__file__).resolve().parent / 'RdpCheck'
if args.mounted_folder:
    try:
        marker = args.mounted_folder / 'check-v1.txt'
        if marker.is_symlink() or not marker.is_file():
            raise OSError()
        with marker.open('rb') as src:
            report['mountedFolder'] = 'read-ok' if src.read(12) == b'RDP-CHECK-1' else 'wrong-marker'
    except OSError:
        report['mountedFolder'] = 'unavailable'
print(json.dumps(report))