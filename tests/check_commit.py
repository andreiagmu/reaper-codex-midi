"""Run tests on a temporary export so uncommitted edits cannot mask a regression."""
import os
import subprocess
import sys
import tempfile
from pathlib import Path


def main(commit):
    env = os.environ.copy()
    # Git hooks can supply a GIT_INDEX_FILE. Never modify the real index.
    with tempfile.TemporaryDirectory(prefix='overlay-tests-') as temp:
        target = Path(temp) / 'source'
        env['GIT_INDEX_FILE'] = str(Path(temp) / 'index')
        subprocess.run(['git', 'read-tree', commit], env=env, check=True)
        subprocess.run(['git', 'checkout-index', '--all', '--prefix=' + target.as_posix() + '/'],
                       env=env, check=True)
        for name in ('test_widget_ids.py', 'tests/widget_ids.lua'):
            if not (target / name).is_file():
                sys.exit('Missing required ID test in revision being pushed: ' + name)
        return subprocess.call([sys.executable, '-I', '-B', '-m', 'unittest', 'discover', '-v'],
                               cwd=target)


if __name__ == '__main__':
    sys.exit(main(sys.argv[1]))
