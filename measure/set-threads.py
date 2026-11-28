"""Branch only (task bfb78433): set nanoda_threads_start of the dft profile in this job's checkout. 4 keeps the default."""
import json
import os
from pathlib import Path

threads = int(os.environ['THREADS'])
if threads not in (4, 2):
    raise SystemExit('THREADS must be 4 or 2')
path = Path('profiles/direct.json')
profiles = json.loads(path.read_text())
if threads != 4:
    profiles['dft']['nanoda_threads_start'] = threads
    path.write_text(json.dumps(profiles, indent=2) + '\n')
print('dft nanoda_threads_start:', profiles['dft'].get('nanoda_threads_start', 'default (4)'))
