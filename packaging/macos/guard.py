# platform: macOS-only -- inlined in each package hook for Mavericks Python 2.7
import sys
del sys.path[0]  # Do not import modules from the installer's current directory.
import errno
import fcntl
import os
import plistlib
import re
import stat
import subprocess

root, phase, incoming, updater, label = sys.argv[1:]
owner = 0
app = 'Applications/Mavericks Paseo.app'
resources = app + '/Contents/Resources'
prefix = 'usr/local/mavergreen/paseo'
command = 'usr/local/mavergreen/bin/paseo'
agent = 'Library/LaunchAgents/' + label + '.plist'
ready = resources + '/.launch-ready'
identifier = 'dev.mavergreen.paseo'


def require(condition, reason):
    if not condition:
        sys.exit('Mavericks Paseo: ' + reason)


def trusted(path, kind=stat.S_ISREG, optional=False):
    parent = os.path.dirname(path)
    if parent and not trusted(parent, stat.S_ISDIR, optional):
        return None
    try:
        info = os.lstat(path)
    except OSError as error:
        if optional and error.errno == errno.ENOENT:
            return None
        raise
    require(kind(info.st_mode) and info.st_uid == owner, 'unexpected owner or type: ' + path)
    if not stat.S_ISLNK(info.st_mode):
        shared = (path, info.st_gid) in [('Applications', 80), ('usr/local', 0), ('usr/local/bin', 0)]
        require(not info.st_mode & (0o002 if shared else 0o022), 'writable path: ' + path)
    if kind != stat.S_ISDIR:
        require(info.st_nlink == 1, 'multiple links: ' + path)
    return info


def plist(path):
    trusted(path)
    with open(path, 'rb') as stream:
        return plistlib.load(stream) if hasattr(plistlib, 'load') else plistlib.readPlist(stream)


def link(path, dest, optional=False):
    if trusted(path, stat.S_ISLNK, optional):
        require(os.readlink(path) == dest, 'foreign link: ' + path)


def matches(path, data):
    trusted(path)
    with open(path, 'rb') as stream:
        require(stream.read(len(data) + 1) == data, 'wrong version: ' + path)


require(os.path.isabs(root) and not os.path.islink(root.rstrip('/') or '/'), 'invalid volume')
os.chdir(root)
trusted('.', stat.S_ISDIR)
trusted('usr/local/bin/mavergreen', optional=True)
if phase != 'postinstall' and not trusted(prefix, stat.S_ISDIR, True):
    for path in [app, updater, agent, command]:
        require(not trusted(path, lambda mode: True, True), 'already exists: ' + path)
    sys.exit(0)

trusted(prefix, stat.S_ISDIR)
expected = ['bin', 'libexec', 'mavergreen.plist']
require(sorted(os.listdir(prefix)) == sorted(expected), 'incomplete or unknown package contents')
manifest = plist(prefix + '/mavergreen.plist')
require(manifest['identifier'] == identifier and manifest['product'] == 'paseo'
        and sorted(manifest['outside']) == sorted([app, updater, agent])
        and manifest['group'] == 'paseo' and manifest['line'] == ''
        and manifest['exports-exclude'] == []
        and manifest['replaces'] == {} and manifest['generated'] == [], 'unknown manifest')
requires = sorted(entry.split('>=')[0] for entry in manifest['requires'])
# spec: releases through 0.22.4-mavericks.11 require openssl35 alone and must stay upgradable.
require(requires == ['libcxx22', 'openssl35'] or phase != 'postinstall' and requires == ['openssl35'],
        'unknown manifest')
version = manifest['version']
require(re.match(r'^[0-9]+(?:\.[0-9]+)*(?:-mavericks\.[0-9]+)?\Z', version), 'invalid version')
data = (version + '\n').encode('ascii')
require(plist(app + '/Contents/Info.plist')['CFBundleIdentifier'] == identifier, 'foreign app')
update_info = plist(updater + '/Contents/Info.plist')
require(update_info['CFBundleIdentifier'] == identifier + '.updater'
        and update_info['CFBundleShortVersionString'] == version, 'foreign updater')
exe = updater + '/Contents/MacOS/paseo-updater'
job = plist(agent)
require(job['Label'] == label and job['ProgramArguments'] == ['/' + exe, '--background'], 'foreign agent')
for path in [exe, app + '/Contents/MacOS/Paseo', resources + '/bin/paseo',
             resources + '/node', prefix + '/libexec/reopen']:
    require(trusted(path).st_mode & 0o111, 'not executable: ' + path)
link(resources + '/app', 'app.asar')
trusted(resources + '/runtime/bootstrap.js')
trusted(resources + '/app.asar/mavericks-lease-' + version + '.cjs')
for entry in ['dist/main.js', 'dist/daemon/node-entrypoint-runner.js',
              'node_modules/@getpaseo/cli/bin/paseo', 'node_modules/@getpaseo/cli/dist/index.js',
              'node_modules/@getpaseo/server/dist/scripts/supervisor-entrypoint.js',
              'node_modules/@getpaseo/server/dist/server/server/daemon-worker.js']:
    trusted(resources + '/app.asar/' + entry)
matches(resources + '/.paseo-managed', data)
for name in requires:
    link(resources + '/' + name, '/usr/local/mavergreen/' + name)
link(prefix + '/bin/paseo', '/' + resources + '/bin/paseo')
require(os.listdir(prefix + '/bin') == ['paseo'] and os.listdir(prefix + '/libexec') == ['reopen'],
        'unknown files in package prefix')
link(command, '../paseo/bin/paseo', phase == 'preinstall')

if phase == 'postinstall':
    require(version == incoming, 'incomplete installation')
    fd = os.open(ready, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0)
    try:
        require(os.write(fd, data) == len(data), 'short write')
        os.fchmod(fd, 0o644)
    finally:
        os.close(fd)
else:
    order = subprocess.check_output(['/bin/sh', '-c', comparator, 'vercmp', incoming, version])
    require(order == b'1\n', 'requires a newer version')
    require(stat.S_IMODE(trusted(ready).st_mode) == 0o644, 'invalid guard permissions')
    fd = os.open(ready, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except IOError as error:
        if error.errno in (errno.EAGAIN, errno.EWOULDBLOCK):
            sys.exit('Mavericks Paseo is in use. Quit the app and stop the daemon and CLI first.')
        raise
    require(os.path.samestat(os.fstat(fd), trusted(ready)), 'launch guard changed')
    require(os.read(fd, len(data) + 1) == data, 'stale launch guard')
    # Shipyard unlinks exports between these two checks. Only preinstall
    # closes the gate. Waiters must recheck the inode after taking LOCK_SH.
    if phase == 'preinstall':
        os.unlink(ready)
