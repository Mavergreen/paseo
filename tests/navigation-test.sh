#!/bin/sh
# platform: host-agnostic
set -eu
[ "$#" -gt 0 ] || exit 77
inputs=$(cd "${1:?pass INPUTS}" && pwd)
cd "$(dirname "$0")/.."
tmp=$(mktemp -d "${TMPDIR:-/tmp}/navigation.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
source=$inputs/converter/runtime/host/EHWindow.m
node build/host-window.cjs "$source" "$tmp/EHWindow.m" "$(dirname "$source")/EHApp.m" "$tmp/EHApp.m"
node - "$tmp" <<'JS'
const assert = require('node:assert/strict')
const fs = require('node:fs')
const dir = process.argv[2]
const source = fs.readFileSync(dir+'/EHWindow.m','utf8')
const host = fs.readFileSync(dir+'/EHApp.m','utf8')
assert.match(host, /if \(_quitting\) return NSTerminateNow;\s*if \(!_paseoWaitingForQuit\)[^]*emit:@"app.beforeQuit"[^]*return NSTerminateLater;/)
assert.match(host, /channelDidDisconnect:[^]*?\[self paseoFinishQuit\];/)
assert.match(host, /@"app.quit"\]\) \{\s*\[self paseoFinishQuit\];/)
assert.match(host, /@"app.cancelQuit"[^]*?_paseoWaitingForQuit = NO;\s*\[NSApp replyToApplicationShouldTerminate:NO\];/)
assert.match(host, /if \(_paseoWaitingForQuit\) \[NSApp replyToApplicationShouldTerminate:YES\];/)
function method(anchor) {
  const start = source.indexOf(anchor)
  assert(start >= 0, anchor)
  return source.slice(start,source.indexOf('\n}',start))
}
assert.match(fs.readFileSync(dir+'/EHApp.m','utf8'), /window.loadId = \[payload\[@"loadId"\] integerValue\];\s*\[window loadURL:url\]/)
assert.match(method('runOpenPanelWithListener:(id)'), /paseoCanDispatch[^]*listener cancel[^]*runModal[^]*document != _paseoDocument[^]*paseoCanDispatch[^]*listener cancel[^]*notePaths/)
assert.match(method('- (BOOL)paseoTrustedDocument {'), /PaseoDocumentURL\(\[\[source initialRequest[^]*PaseoDocumentURL\(\[\[source request[^]*PaseoDocumentURL\(\[response URL[^]*statusCode\] == 200[^]*text\/html/)
assert.match(method('- (BOOL)paseoCanDispatch {'), /_paseoDocument == \[\[_webView mainFrame\] dataSource\][^]*paseoTrustedDocument/)
assert.match(method('loadURL:(NSString'), /!PaseoDocumentURL\(target\)\) .*paseoRejectLoad.*return;/)
assert.match(method('- (void)paseoRejectLoad'), /window.didFailLoad[^]*_windowId[^]*_loadId[^]*@\(-1002\)/)
assert.match(method('didFinishLoadForFrame:'), /frame == \[sender mainFrame\] && !\[self paseoCanDispatch\][^]*paseoRejectLoad[^]*return;[^]*window.didFinishLoad/)
assert.match(method('didClearWindowObject:'), /sender != _webView \|\| frame != \[sender mainFrame\].*return;[^]*setOwner:nil[^]*!\[self paseoTrustedDocument\][^]*setValue:_bridge[^]*_preloadSource/)
for (const name of ['dispatchToRenderer:', 'evaluateJavaScript:', 'notePaths:'])
  assert.match(method(name), /\{\s*if \(!\[self paseoCanDispatch\]\)/, name)
for (const name of ['sendSync:(NSString', 'send:(NSString', 'preloadFailed:(NSString'])
  assert.match(method(name), /\{\s*if \(!\[_owner paseoCanDispatch\]\)/, name)
for (const name of ['decidePolicyForNavigationAction:', 'decidePolicyForMIMEType:'])
  assert.match(method(name), /sender == _webView[^]*frame == \[sender mainFrame\][^]*PaseoDocumentURL[^]*listener use[^]*listener ignore/)
assert.match(method('decidePolicyForNewWindowAction:'), /\{\s*\[listener ignore\];$/)
assert.match(method('createWebViewWithRequest:'), /\{\s*return nil;$/)
assert.match(method('willSendRequest:'), /if \(redirectResponse[^]*return nil;/)
assert.doesNotMatch(source, /openURL:|beginDownloadWithRequest:|setWebSecurityEnabled:NO|window.openRequest/)
fs.writeFileSync(dir+'/policy.c', '#include <assert.h>\n#include <string.h>\n'+method('static int PaseoRoute(')+'\n}\n')
console.log('PASS generated host guard placement')
JS
cat >>"$tmp/policy.c" <<'C'
int main(void) {
    assert(PaseoRoute("paseo://app/"));
    assert(PaseoRoute("paseo://app/server/a-b_123?x=%20#view"));
    const char *blocked[] = {
        "https://app/", "file:///etc/passwd", "data:text/html,", "javascript:alert(1)",
        "about:blank", "paseo://app", "paseo://app:80/", "paseo://app@evil/",
        "paseo://user@app/", "paseo://app.evil/", "paseo://app//evil",
        "paseo://app/../x", "paseo://app/a/./b", "paseo://app/a\\b",
        "paseo://app/%2e%2E/x", "paseo://app/%252E%252E", "paseo://app/a%2fb",
        "paseo://app/file.svg", "paseo://app/index.html#/"
    };
    for (unsigned i=0; i<sizeof blocked/sizeof *blocked; ++i) assert(!PaseoRoute(blocked[i]));
    assert(!PaseoRoute(NULL));
}
C
cc -std=c99 -Wall -Werror "$tmp/policy.c" -o "$tmp/policy"
"$tmp/policy"
echo 'PASS native route predicate'
{ cat "$source"; echo '// drift'; } >"$tmp/drift.m"
if node build/host-window.cjs "$tmp/drift.m" "$tmp/bad.m" 2>"$tmp/error"; then exit 1; fi
grep -q 'Unexpected EHWindow.m' "$tmp/error"
test ! -e "$tmp/bad.m"
echo 'PASS rejected converter drift'
