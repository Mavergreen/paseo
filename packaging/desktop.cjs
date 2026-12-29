'use strict'
const fs = require('node:fs')
const path = require('node:path')
const { execFileSync } = require('node:child_process')
const { convert } = require('./asar.cjs')

function replaceOnce(text, anchor, replacement) {
  const parts = text.split(anchor)
  if (parts.length !== 2) throw Error('Missing or duplicate patch anchor: ' + anchor)
  return parts.join(replacement)
}

function edit(file, changes) {
  let text = fs.readFileSync(file, 'utf8')
  for (const [from, to] of changes) text = replaceOnce(text, from, to)
  const notice = '/* Modified by Mavergreen for Mavericks. */'
  const offset = text.startsWith('#!') ? text.indexOf('\n') + 1 : 0
  if (!text.startsWith(notice, offset)) text = text.slice(0, offset) + notice + text.slice(offset)
  fs.writeFileSync(file, text)
}

function patch(res) {
  require('./codex-release.cjs')(res+'/app/node_modules/@getpaseo/server/dist/server/server/agent',edit)
  edit(res+'/app/node_modules/node-pty/lib/unixTerminal.js', [
    ["helperPath = helperPath.replace('app.asar', 'app.asar.unpacked');", '']
  ])
  const main = res+'/app/dist/main.js'
  const source = fs.readFileSync(main,'utf8')
  const start = source.includes('electron_1.protocol.handle(app_scheme_js_1.APP_SCHEME,')
    ? source.indexOf('electron_1.protocol.handle(app_scheme_js_1.APP_SCHEME,')
    : source.indexOf('electron_1.protocol.handle(APP_SCHEME,')
  const end = start === -1 ? -1 : source.indexOf('    await applyAppIcon();', start)
  if (start === -1 || end === -1) throw Error('Unexpected desktop protocol handler')
  const original = source.slice(start, end)
  const replacements = new Map([
    ['8a16fc2dc263b1c9c17a881ad9ca3b6ec83179f5ec3878678b70fd66ed6b0906',
     'electron_1.protocol.handle(APP_SCHEME, require("./mavericks-assets.cjs")(appDistDir));\n'],
    ['1053fcd3eaa69c6d77625d2f59d2746ec5444161e7f1da73ca7b79128e6f6e2a',
     'electron_1.protocol.handle(app_scheme_js_1.APP_SCHEME, require("./mavericks-assets.cjs")(getAppDistDir()));\n'],
  ])
  const replacement = replacements.get(require('node:crypto').createHash('sha256').update(original).digest('hex'))
  if (!replacement) throw Error('Unexpected desktop protocol handler')
  fs.copyFileSync(__dirname+'/assets.cjs',res+'/app/dist/mavericks-assets.cjs')
  // spec: INGREDIENTS.md "Carried workarounds" (Chromium compositor watchdog)
  edit(main, [
    [original, replacement],
    ['    (0, index_js_2.setupDarwinCompositorWatchdog)(mainWindow);\n', '']
  ])
  edit(res+'/app/dist/daemon/runtime-paths.js', [
    ['"app.asar.unpacked", "dist"', '"app.asar", "dist"']
  ])
  require('./sparkle.cjs')(res,edit)
  require('./lease.cjs')(res,edit,process.env.PASEO_VERSION)
  for (const file of ['prepare-update.cjs','update-idle.cjs'])
    fs.copyFileSync(__dirname+'/'+file,res+'/app/dist/daemon/'+file)
  const stop = 'async function stopDesktopDaemon(reason = DEFAULT_DESKTOP_DAEMON_STOP_REASON, confirmedInstance) {'
  edit(res+'/app/dist/daemon/daemon-manager.js', [
    ['async function startDaemon() {', `let restartPending = false;
const restartToken = Symbol("confirmed desktop restart");
electron_1.app.on("mavericks-prepare-update", require("./prepare-update.cjs")({
    status: resolveDesktopDaemonStatus,
    idle: isIdleForUpdate,
    settings: () => desktop_settings_electron_js_1.getDesktopSettingsStore().get(),
    dialog: options => electron_1.dialog.showMessageBox(options),
    valid: ticket => electron_1.app.mavericksUpdateValid(ticket),
    reply: (ticket, allow) => electron_1.app.mavericksUpdateReply(ticket, allow),
    stop: current => stopDesktopDaemon("app_update", undefined, current, restartToken),
    exit: () => electron_1.app.exit(0)
}));
async function isIdleForUpdate(current) {
    return require("./update-idle.cjs").check(current, readDesktopManagedLocalCredential);
}
async function startDaemon() {`],
    [stop, `async function stopDesktopDaemon(reason = DEFAULT_DESKTOP_DAEMON_STOP_REASON, confirmedInstance, approvedRestart, token) {
    if (isReplacement(reason) && (!approvedRestart || token !== restartToken)) throw Error("Updates cannot stop the running daemon without confirmation.");`],
    ['const launchedThisSession = Boolean(instance &&', `if (approvedRestart && (home !== approvedRestart.home ||
        instance?.desktopManaged !== true || instance.pid !== approvedRestart.pid ||
        instance.startedAt !== approvedRestart.startedAt ||
        !(await replacesDesktopDaemon(reason, instance)))) throw Error("Daemon changed before restart.");
    const launchedThisSession = Boolean(instance &&`],
    ['"daemon version mismatch, restarting"', '"daemon version mismatch"'],
    ['await stopDesktopDaemon("version_mismatch");', `if (current.status !== "running" || !Number.isSafeInteger(current.pid) ||
                current.pid <= 0 || !current.startedAt) return current;
            if (restartPending) return current;
            restartPending = true;
            try {
                const choice = await electron_1.dialog.showMessageBox({
                    type: "warning", buttons: ["Keep Running", "Restart Daemon"], defaultId: 0, cancelId: 0,
                    message: "Restart the built-in daemon to use this version of Paseo?",
                    detail: "Restarting can interrupt active work and pending approvals. Older daemons may also close terminals. Keep running if you need to finish work first."
                });
                if (choice?.response !== 1) return resolveDesktopDaemonStatus();
                const latest = await resolveDesktopDaemonStatus();
                if (latest.status !== "running" || !latest.desktopManaged ||
                    latest.version !== current.version || latest.pid !== current.pid ||
                    latest.startedAt !== current.startedAt || latest.home !== current.home ||
                    !(await desktop_settings_electron_js_1.getDesktopSettingsStore().get()).daemon.manageBuiltInDaemon)
                    return latest;
                if (!await isIdleForUpdate(latest)) {
                    await electron_1.dialog.showMessageBox({ type: "warning", buttons: ["OK"],
                        message: "Paseo could not verify that the daemon is idle. Finish work and pending approvals before restarting." });
                    return latest;
                }
                const result = await stopDesktopDaemon("version_mismatch", undefined, current, restartToken);
                if (result.status !== "stopped") return result;
                assertBuiltInDaemonManagementEnabled(await desktop_settings_electron_js_1.getDesktopSettingsStore().get());
                if (getPaseoHome() !== current.home) throw Error("Daemon home changed during restart.");
            } finally {
                restartPending = false;
            }`]
  ])
  const cli = res+'/app/dist/integrations/cli-install/index.js'
  if (!fs.readFileSync(cli,'utf8').includes('exports.getBundledCliShimPath = exports.uninstallCli = exports.installCli = exports.getCliInstallStatus'))
    throw Error('Unexpected desktop CLI exports')
  fs.copyFileSync(__dirname+'/cli-install.cjs',cli)
  require('./renderer.cjs')(res,replaceOnce)
}

function assemble(inputs, runtimes, output, tmp) {
  const converter = tmp+'/converter'
  const app = tmp+'/Mavericks Paseo.app'
  const res = app+'/Contents/Resources'
  for (const dir of ['src', 'runtime/js'])
    fs.cpSync(inputs+'/converter/'+dir, converter+'/'+dir, { recursive:true })
  // spec: keep Paseo's bundle edits in retarget.py until the converter accepts
  // a product plist transform on every build host.
  edit(converter+'/src/convert.js', [
    ["const plistChanges = retargetInfoPlist(path.join(destContents, 'Info.plist'), '10.9');",
     'const plistChanges = [];'],
    ['const webKitVersion = installedWebKitVersion();', 'const webKitVersion = null;'],
    ['const healed = healTree(destResources);', 'const healed = [];']
  ])
  edit(converter+'/runtime/js/bootstrap.js', [
    ['  Module._load(entry, null, true);', '  process.argv.splice(1, 1);\n  Module._load(entry, null, true);']
  ])
  // Paseo cancels the first quit, drains its owned daemon and calls app.exit().
  edit(converter+'/runtime/js/electron/app.js', [
    ["ctx.channel.on('event:app.beforeQuit', () => app.emit('before-quit', {}));",`ctx.channel.on('event:app.prepareUpdate', ({ticket}) => app.emit('mavericks-prepare-update', ticket));
  app.mavericksUpdateValid = ticket => ctx.channel.call('app.updateValid', {ticket});
  app.mavericksUpdateReply = (ticket, allow) => ctx.channel.call('app.updateReply', {ticket, allow});
  let quitPending = false;
  function requestQuit() {
    if (quitPending) return;
    quitPending = true;
    const event = { defaultPrevented: false, preventDefault() { this.defaultPrevented = true; } };
    try { app.emit('before-quit', event); }
    catch (error) {
      quitPending = false;
      ctx.channel.post('app.cancelQuit', {});
      throw error;
    }
    if (!event.defaultPrevented) ctx.channel.post('app.quit', {});
  }
  ctx.channel.on('event:app.beforeQuit', requestQuit);`],
    ["quit: () => ctx.channel.post('app.quit', {}),", "quit: requestQuit,"]
  ])
  // spec: INGREDIENTS.md "Carried workarounds" (IPC callSync backpressure)
  edit(converter+'/runtime/js/channel.js', [
    ["const { EventEmitter } = require('events');",
     `const { EventEmitter } = require('events');
const { StringDecoder } = require('string_decoder');

const SLEEP_ARRAY = new Int32Array(new SharedArrayBuffer(4));`],
    [`    this.fd = fd;
    this.deferred = [];`,
     `    this.fd = fd;
    this.deferred = [];
    this.syncDepth = 0;
    this.syncWaiters = new Map();
    this.decoder = new StringDecoder('utf8');`],
    [`  onData(chunk) {
    this.buffer += chunk.toString('utf8');`,
     `  onData(chunk) {
    this.buffer += typeof chunk === 'string' ? chunk : this.decoder.write(chunk);`],
    [`  // A blocking request to the host. Several Electron APIs — clipboard, screen,
  // systemPreferences, safeStorage — return values synchronously, and cannot be
  // implemented faithfully on top of an async channel. The socket is paused and
  // read directly; frames that arrive meanwhile are replayed afterwards so
  // nothing is lost.
  callSync(method, payload, timeoutMs = 20000) {
    const id = this.nextId++;
    this.write({ t: 'cmd', id, m: method, p: payload || {} });
    this.socket.pause();
    const chunk = Buffer.alloc(65536);
    const deadline = Date.now() + timeoutMs;
    let result = null;
    let settled = false;
    try {
      while (!settled && Date.now() < deadline) {
        let read = 0;
        try {
          read = fs.readSync(this.fd, chunk, 0, chunk.length, null);
        } catch (err) {
          if (err.code === 'EAGAIN') continue;      // nothing ready yet
          if (err.code === 'EOF') break;
          throw err;
        }
        if (read === 0) break;
        this.buffer += chunk.slice(0, read).toString('utf8');
        let index;
        while ((index = this.buffer.indexOf('\\n')) >= 0) {
          const line = this.buffer.slice(0, index);
          this.buffer = this.buffer.slice(index + 1);
          if (!line) continue;
          let frame;
          try { frame = JSON.parse(line); } catch (err) { continue; }
          if (frame.t === 'res' && frame.id === id) {
            if (frame.ok) result = frame.r;
            else console.error(\`[main] sync call \${method} failed: \${frame.e}\`);
            settled = true;
          } else if (frame.t === 'call') {
            // A request the host is itself blocked on. Deferring it would
            // leave both sides waiting for each other, so it is answered
            // right here.
            this.route(frame);
          } else {
            this.deferred.push(frame);   // handled once the socket resumes
          }
        }
      }
    } finally {
      this.socket.resume();
      const pending = this.deferred;
      this.deferred = [];
      for (const frame of pending) setImmediate(() => this.route(frame));
    }
    if (!settled) console.error(\`[main] sync call \${method} timed out\`);
    this.trace(method, deadline - timeoutMs);
    return result;
  }`,
     `  hasPendingWrites() {
    if (!this.socket || this.socket.destroyed) return true;
    if (this.socket.writableLength > 0) return true;
    const handle = this.socket._handle;
    return !!(handle && handle.writeQueueSize > 0);
  }

  // A blocking request to the host. Several Electron APIs — clipboard, screen,
  // systemPreferences, safeStorage — return values synchronously, and cannot be
  // implemented faithfully on top of an async channel. The socket is paused and
  // read directly; frames that arrive meanwhile are replayed afterwards so
  // nothing is lost.
  callSync(method, payload, timeoutMs = 20000) {
    const startedAt = Date.now();
    // If async writes are still queued on this socket, a synchronous wait
    // blocks libuv from flushing them so the host can never receive this
    // command until the timeout expires. Bail out immediately so the event
    // loop can drain the write queue instead of livelocking.
    if (this.hasPendingWrites()) {
      if (process.env.EH_DEBUG)
        console.error(\`[main] sync call \${method} skipped: socket write queue busy\`);
      this.trace(method, startedAt);
      return null;
    }
    const id = this.nextId++;
    this.write({ t: 'cmd', id, m: method, p: payload || {} });
    if (this.hasPendingWrites()) {
      if (process.env.EH_DEBUG)
        console.error(\`[main] sync call \${method} skipped: command queued on backpressured socket\`);
      this.trace(method, startedAt);
      return null;
    }
    if (this.syncDepth === 0) this.socket.pause();
    this.syncDepth++;
    this.syncWaiters.set(id, null);
    const chunk = Buffer.alloc(65536);
    const deadline = startedAt + timeoutMs;
    let result = null;
    let settled = false;
    const consumeReply = (frame) => {
      if (frame.ok) result = frame.r;
      else console.error(\`[main] sync call \${method} failed: \${frame.e}\`);
      settled = true;
    };
    try {
      while (!settled && Date.now() < deadline) {
        const queued = this.syncWaiters.get(id);
        if (queued) { consumeReply(queued); break; }
        let read = 0;
        try {
          read = fs.readSync(this.fd, chunk, 0, chunk.length, null);
        } catch (err) {
          if (err.code === 'EAGAIN') {
            const remaining = deadline - Date.now();
            if (remaining > 0) Atomics.wait(SLEEP_ARRAY, 0, 0, Math.min(2, remaining));
            continue;
          }
          if (err.code === 'EOF') break;
          throw err;
        }
        if (read === 0) break;
        this.buffer += this.decoder.write(chunk.subarray(0, read));
        let index;
        while ((index = this.buffer.indexOf('\\n')) >= 0) {
          const line = this.buffer.slice(0, index);
          this.buffer = this.buffer.slice(index + 1);
          if (!line) continue;
          let frame;
          try { frame = JSON.parse(line); } catch (err) { continue; }
          if (frame.t === 'res' && frame.id === id) {
            consumeReply(frame);
          } else if (frame.t === 'res' && this.syncWaiters.has(frame.id)) {
            this.syncWaiters.set(frame.id, frame);
          } else if (frame.t === 'call') {
            // A request the host is itself blocked on. Deferring it would
            // leave both sides waiting for each other, so it is answered
            // right here.
            this.route(frame);
            const arrived = this.syncWaiters.get(id);
            if (!settled && arrived) consumeReply(arrived);
          } else {
            this.deferred.push(frame);   // handled once the socket resumes
          }
        }
      }
    } finally {
      this.syncWaiters.delete(id);
      this.syncDepth--;
      if (this.syncDepth === 0) {
        this.socket.resume();
        const pending = this.deferred;
        this.deferred = [];
        for (const frame of pending) setImmediate(() => this.route(frame));
      }
    }
    if (!settled) console.error(\`[main] sync call \${method} timed out\`);
    this.trace(method, startedAt);
    return result;
  }`]
  ])
  function install(source, target) {
    fs.accessSync(source, fs.constants.X_OK)
    fs.mkdirSync(path.dirname(target), {recursive:true})
    fs.copyFileSync(source, target)
    fs.chmodSync(target, 0o755)
  }
  install(runtimes+'/node', converter+'/vendor/node')
  install(runtimes+'/electron-webkit-host', converter+'/runtime/prebuilt/electron-webkit-host')
  convert(converter, inputs+'/upstream/Paseo.app', app)
  // spec: INGREDIENTS.md "Node inside the app"
  for (const name of fs.readdirSync(runtimes).filter(name => /^libnode\.\d+\.dylib$/.test(name)))
    install(runtimes+'/'+name, res+'/'+name)
  patch(res)
  const modules = res+'/app/node_modules/'
  const pinned = /^VERSION=(\S+)$/m.exec(fs.readFileSync(__dirname+'/../components/esbuild/version','utf8'))[1]
  for (const name of ['@esbuild/darwin-x64', 'esbuild']) {
    const bundled = JSON.parse(fs.readFileSync(modules+name+'/package.json','utf8')).version
    if (bundled !== pinned)
      throw Error(`Paseo bundles ${name} ${bundled} but components/esbuild/version builds ${pinned}; esbuild refuses a binary of another version, so set VERSION=${bundled} and let the pins bot refresh the hashes`)
  }
  for (const name of ['@esbuild/darwin-x64/bin/esbuild', 'esbuild/bin/esbuild'])
    install(runtimes+'/esbuild', modules+name)
  for (const name of ['pty.node', 'spawn-helper'])
    install(runtimes+'/'+name, modules+'node-pty/prebuilds/darwin-x64/'+name)
  for (const name of ['@msgpackr-extract/msgpackr-extract-darwin-x64/node.napi.glibc.node'])
    fs.unlinkSync(modules+name)
  install(__dirname+'/paseo', res+'/bin/paseo')
  fs.copyFileSync(inputs+'/converter/LICENSE', res+'/LICENSE.Electron-Converter')
  fs.copyFileSync(inputs+'/upstream/Paseo.app/Contents/Resources/LICENSES.chromium.html',
                  res+'/LICENSES.chromium.html')
  const plist = app+'/Contents/Info.plist'
  const manifestFile = res+'/conversion-manifest.json'
  const manifest = JSON.parse(fs.readFileSync(manifestFile))
  manifest.infoPlistChanges = JSON.parse(execFileSync('python3',
    ['-I', __dirname+'/retarget.py', plist], {encoding:'utf8'}))
  delete manifest.convertedAt
  manifest.source = 'Paseo.app'
  fs.writeFileSync(manifestFile, JSON.stringify(manifest, null, 2)+'\n')
  fs.renameSync(app, output)
}

if (require.main === module) {
  const [inputs, runtimes, output] = process.argv.slice(2).map(file => path.resolve(file))
  if (!output.endsWith('.app')) throw Error('Expected an .app output')
  if (fs.lstatSync(output, {throwIfNoEntry:false})) throw Error('Output exists: '+output)
  const tmp = fs.mkdtempSync(path.dirname(output)+'/.convert-')
  try { assemble(inputs, runtimes, output, tmp) }
  finally { fs.rmSync(tmp, {recursive:true, force:true}) }
}
module.exports = { replaceOnce }
