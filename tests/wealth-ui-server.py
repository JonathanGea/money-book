"""Launch a disposable PGlite server for wealth-ui.py from the project root."""
from pathlib import Path
from shutil import copytree
import os
import subprocess
import sys
import tempfile

root = Path.cwd()
with tempfile.TemporaryDirectory(dir=root) as name:
    sandbox = Path(name)
    for item in ['node_modules', 'dist', 'src', 'package.json']:
        (sandbox / item).symlink_to(root / item)
    copytree(root / 'server', sandbox / 'server')
    (sandbox / 'db').mkdir()
    (sandbox / 'db/migrations').symlink_to(root / 'db/migrations')
    (sandbox / 'db/demo.sql').write_text("insert into categories(id,name) values ('bills','Bills');")
    env = dict(os.environ, MONEYBOOK_DEMO='1', MONEYBOOK_DEMO_PATH='memory://',
               MONEYBOOK_FIXTURE_CLOCK='1', PORT=sys.argv[1])
    env.pop('DATABASE_URL', None)
    env.pop('OWNER_ACCESS_TOKEN', None)
    subprocess.run(['node', 'server/app.ts'], cwd=sandbox, env=env, check=True)
