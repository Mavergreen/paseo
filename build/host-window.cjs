'use strict'
const fs = require('node:fs')
const { createHash } = require('node:crypto')
const { replaceOnce } = require('../packaging/desktop.cjs')

// Product-specific policy until Drydock offers per-document bridge isolation.
// Re-audit all dispatch paths when the converter pin moves.
const source = fs.readFileSync(process.argv[2], 'utf8')
if (createHash('sha256').update(source).digest('hex') !==
    'ebf2e1b42e03c387efc624689c4a4e76855c5fe2f31c6ffea41eaeff3749bc47')
  throw Error('Unexpected EHWindow.m, review navigation policy before repinning')
let out = source
function change(anchor, replacement) {
  out = replaceOnce(out,anchor,replacement)
}
function guard(signature, condition, result='') {
  change(signature, signature+'\n    if (!'+condition+') return'+result+';')
}
function replaceBlock(start, end, replacement) {
  const a = out.indexOf(start)
  const b = out.indexOf(end,a)
  if (a < 0 || b <= a) throw Error('Missing policy boundary '+start)
  change(out.slice(a,b),replacement)
}

change('@implementation EHBridge', `#include <string.h>

// Only the extensionless SPA fallback can be a privileged document.
// Inspect the serialized authority and path before percent decoding.
static int PaseoRoute(const char *url) {
    const char prefix[] = "paseo://app/";
    if (!url || strncmp(url, prefix, sizeof prefix - 1)) return 0;
    const char *path = url + sizeof prefix - 1;
    for (const char *p = path; *p && *p != '?' && *p != '#'; ++p) {
        if (*p == '/') {
            if (p == path || p[-1] == '/') return 0;
        } else if (!strchr("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_~", *p)) {
            return 0;
        }
    }
    return 1;
}

static BOOL PaseoDocumentURL(NSURL *url) {
    return [[url scheme] isEqualToString:@"paseo"] && [[url host] isEqualToString:@"app"] &&
           PaseoRoute([[url absoluteString] UTF8String]);
}

@interface WebDataSource (PaseoResponse)
- (NSURLResponse *)response;
@end

@interface EHWindow (PaseoPolicy)
- (BOOL)paseoCanDispatch;
@end

@implementation EHBridge`)

change('    _bridge = [[EHBridge alloc] init];\n    [_bridge setOwner:self];', '')
change('    EHBridge *_bridge;', '    EHBridge *_bridge;\n    WebDataSource *_paseoDocument;')
change('- (void)teardown {', `- (void)teardown {
    [_paseoDocument release];
    _paseoDocument = nil;`)
change('[prefs setJavaScriptCanOpenWindowsAutomatically:YES];',
       '[prefs setJavaScriptCanOpenWindowsAutomatically:NO];')
replaceBlock("    // Electron's webSecurity:", '\n}\n\n// Accepts #rgb', `    if ([prefs respondsToSelector:@selector(setWebSecurityEnabled:)])
        [prefs setWebSecurityEnabled:YES];`)

change('- (void)loadURL:(NSString *)url {', `- (BOOL)paseoTrustedDocument {
    WebDataSource *source = [[_webView mainFrame] dataSource];
    NSURLResponse *response = [source response];
    return !_hostWindowId && PaseoDocumentURL([[source initialRequest] URL]) &&
        PaseoDocumentURL([[source request] URL]) && PaseoDocumentURL([response URL]) &&
        [response isKindOfClass:[NSHTTPURLResponse class]] &&
        [(NSHTTPURLResponse *)response statusCode] == 200 &&
        [[response MIMEType] isEqualToString:@"text/html"];
}

- (BOOL)paseoCanDispatch {
    return _paseoDocument && _paseoDocument == [[_webView mainFrame] dataSource] &&
        [self paseoTrustedDocument];
}

- (void)paseoRejectLoad {
    [_channel emit:@"window.didFailLoad" payload:@{
        @"windowId": @(_windowId), @"loadId": @(_loadId),
        @"errorCode": @(-1002), @"errorDescription": @"Blocked Paseo navigation", @"url": @""}];
}

- (void)loadURL:(NSString *)url {`)
change('if (!target) { NSLog(@"[host] bad URL: %@", url); return; }',
       'if (_hostWindowId || !PaseoDocumentURL(target)) { [self paseoRejectLoad]; return; }')
const inject = '    [windowObject setValue:_bridge forKey:@"__electronHostBridge"];'
change(inject, `    if (sender != _webView || frame != [sender mainFrame]) return;
    [_bridge setOwner:nil];
    [_bridge release];
    _bridge = nil;
    [_paseoDocument release];
    _paseoDocument = nil;
    if (!windowObject || ![self paseoTrustedDocument]) return;
    _paseoDocument = [[frame dataSource] retain];
    _bridge = [[EHBridge alloc] init];
    [_bridge setOwner:self];
`+inject)
guard('- (NSString *)sendSync:(NSString *)payloadJSON {','[_owner paseoCanDispatch]', ' @"{}"')
for (const sig of ['send:(NSString *)payloadJSON','preloadFailed:(NSString *)message'])
  guard('- (void)'+sig+' {','[_owner paseoCanDispatch]')
guard('- (NSString *)evaluateJavaScript:(NSString *)script {','[self paseoCanDispatch]', ' nil')
for (const sig of ['dispatchToRenderer:(NSDictionary *)message','notePaths:(NSArray *)paths'])
  guard('- (void)'+sig+' {','[self paseoCanDispatch]')

const panel = '- (void)runOpenPanelWithListener:(id)listener allowMultiple:(BOOL)allowMultiple {'
change(panel, panel+`
    if (![self paseoCanDispatch]) {
        if ([listener respondsToSelector:@selector(cancel)]) [listener cancel];
        return;
    }
    WebDataSource *document = [[_paseoDocument retain] autorelease];`)
change('if ([panel runModal] != NSFileHandlingPanelOKButton) {',
       `if ([panel runModal] != NSFileHandlingPanelOKButton ||
        document != _paseoDocument || ![self paseoCanDispatch]) {`)

const finish = '- (void)webView:(WebView *)sender didFinishLoadForFrame:(WebFrame *)frame {'
change(finish, finish+`
    if (sender != _webView) return;
    if (frame == [sender mainFrame] && ![self paseoCanDispatch]) {
        [self paseoRejectLoad];
        return;
    }`)

replaceBlock('// window.open and target=_blank.', '// Page console output', `- (WebView *)webView:(WebView *)sender createWebViewWithRequest:(NSURLRequest *)request {
    return nil;
}

- (void)webView:(WebView *)sender decidePolicyForNewWindowAction:(NSDictionary *)actionInformation
        request:(NSURLRequest *)request newFrameName:(NSString *)frameName
        decisionListener:(id<WebPolicyDecisionListener>)listener {
    [listener ignore];
}

- (void)webView:(WebView *)sender decidePolicyForNavigationAction:(NSDictionary *)actionInformation
        request:(NSURLRequest *)request frame:(WebFrame *)frame
        decisionListener:(id<WebPolicyDecisionListener>)listener {
    if (sender == _webView && !_hostWindowId && frame == [sender mainFrame] &&
        PaseoDocumentURL([request URL])) [listener use];
    else [listener ignore];
}

- (void)webView:(WebView *)sender decidePolicyForMIMEType:(NSString *)type
        request:(NSURLRequest *)request frame:(WebFrame *)frame
        decisionListener:(id<WebPolicyDecisionListener>)listener {
    if (sender == _webView && !_hostWindowId && frame == [sender mainFrame] &&
        PaseoDocumentURL([request URL]) && [type isEqualToString:@"text/html"]) [listener use];
    else [listener ignore];
}

`)
change('    if ([app hasWebRequestListenerFor:@"beforeRequest" url:url]) {',
       `    if (redirectResponse || sender != _webView || _hostWindowId) return nil;
    if ([app hasWebRequestListenerFor:@"beforeRequest" url:url]) {`)
replaceBlock('            NSMutableURLRequest *moved', '\n        }\n    }\n\n    if ([app hasWebRequestListenerFor:@"beforeSendHeaders"', '            return nil;')
const app = fs.readFileSync(process.argv[4], 'utf8')
const tagged = replaceOnce(app, '[[self windowForPayload:payload] loadURL:url];',
  `EHWindow *window = [self windowForPayload:payload];
        window.loadId = [payload[@"loadId"] integerValue];
        [window loadURL:url];`)
fs.writeFileSync(process.argv[3],out)
const update = replaceOnce(tagged, '- (void)applicationDidFinishLaunching:(NSNotification *)notification {',
  fs.readFileSync(__dirname+'/update-host.inc','utf8')+`
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    [[NSDistributedNotificationCenter defaultCenter] addObserver:self selector:@selector(paseoPrepare:)
        name:@"dev.mavergreen.paseo.prepareUpdate" object:nil
        suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];`)
const pending = replaceOnce(update, '    BOOL _quitting;', '    BOOL _quitting;\n    BOOL _paseoWaitingForQuit;\n    NSString *_paseoTicket;\n    NSRunningApplication *_paseoSender;\n    NSTimeInterval _paseoDeadline;')
const deferred = replaceOnce(pending, `    [_channel emit:@"app.beforeQuit" payload:@{}];
    return NSTerminateNow;`, `    if (!_paseoWaitingForQuit) {
        _paseoWaitingForQuit = YES;
        [_channel emit:@"app.beforeQuit" payload:@{}];
    }
    return NSTerminateLater;`)
// The JS side finishes through app.exit(). Channel loss can race its final command.
const completed = replaceOnce(deferred, `    _quitting = YES;
    [NSApp terminate:nil];`, `    [self paseoFinishQuit];
}

- (void)paseoFinishQuit {
    if (_quitting) return;
    _quitting = YES;
    if (_paseoWaitingForQuit) [NSApp replyToApplicationShouldTerminate:YES];
    else [NSApp terminate:nil];`)
const cancellable = replaceOnce(completed, '    if ([method isEqualToString:@"app.quit"]) {', `    if ([method isEqualToString:@"app.updateValid"]) return @([self paseoValid:payload[@"ticket"]]);
    if ([method isEqualToString:@"app.updateReply"]) return @([self paseoReply:payload]);
    if ([method isEqualToString:@"app.cancelQuit"]) {
        if (_paseoWaitingForQuit && !_quitting) {
            _paseoWaitingForQuit = NO;
            [NSApp replyToApplicationShouldTerminate:NO];
        }
        return [NSNull null];
    }
    if ([method isEqualToString:@"app.quit"]) {`)
fs.writeFileSync(process.argv[5], replaceOnce(cancellable, `        _quitting = YES;
        [NSApp terminate:nil];`, '        [self paseoFinishQuit];'))
