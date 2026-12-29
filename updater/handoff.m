#import <Cocoa/Cocoa.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/file.h>

@interface MavericksUpdaterDelegate : NSObject
@end

static NSString *const desktop = @"/Applications/Mavericks Paseo.app";
static NSString *const cli = @"/Applications/Mavericks Paseo.app/Contents/Resources/bin/paseo";
static NSString *const reply = @"dev.mavergreen.paseo.updateAnswer";
static NSString *const reopen = @"PaseoReopenVersion";
static NSString *const restartDaemon = @"PaseoRestartDaemonVersion";
static NSString *const restartDaemonHome = @"PaseoRestartDaemonHome";
static NSInvocation *resumeInstall;
static NSRunningApplication *client;
static NSString *ticket, *targetVersion, *stoppedDaemonHome;
static NSTimer *timer;
static NSDate *deadline;
static BOOL accepted;
static BOOL stoppingDaemon;
static BOOL triedKeepFallback;
static NSTask *stopTask;

static BOOL idle(void) {
    int fd = open([desktop stringByAppendingPathComponent:@"Contents/Resources/.launch-ready"].fileSystemRepresentation, O_RDONLY | O_NOFOLLOW | O_NONBLOCK);
    if (fd < 0) return NO;
    BOOL ok = flock(fd, LOCK_EX | LOCK_NB) == 0;
    close(fd);
    return ok;
}

static NSDictionary *daemonStatus(void) {
    if (![[NSFileManager defaultManager] isExecutableFileAtPath:cli]) return nil;
    NSTask *task = [NSTask new];
    task.launchPath = cli;
    task.arguments = @[@"daemon", @"status", @"--json"];
    NSPipe *out = [NSPipe pipe];
    task.standardOutput = out;
    task.standardError = [NSFileHandle fileHandleWithNullDevice];
    @try {
        [task launch];
    } @catch (NSException *exception) {
        (void)exception;
        return nil;
    }
    NSData *data = [[out fileHandleForReading] readDataToEndOfFile];
    [task waitUntilExit];
    if (task.terminationStatus != 0 || !data.length) return nil;
    id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    return [obj isKindOfClass:[NSDictionary class]] ? obj : nil;
}

static BOOL launchStopDaemon(NSString *home, BOOL keepTerminals) {
    if (![[NSFileManager defaultManager] isExecutableFileAtPath:cli] || !home.length) return NO;
    NSTask *task = [NSTask new];
    task.launchPath = cli;
    task.arguments = keepTerminals
        ? @[@"daemon", @"stop", @"--home", home, @"--keep-terminals", @"--json"]
        : @[@"daemon", @"stop", @"--home", home, @"--json"];
    task.standardOutput = [NSFileHandle fileHandleWithNullDevice];
    task.standardError = [NSFileHandle fileHandleWithNullDevice];
    @try {
        [task launch];
    } @catch (NSException *exception) {
        (void)exception;
        return NO;
    }
    stopTask = task;
    return YES;
}

@implementation MavericksUpdaterDelegate (Paseo)
- (void)paseoEnd:(BOOL)proceed {
    [timer invalidate];
    timer = nil;
    stoppingDaemon = NO;
    triedKeepFallback = NO;
    if (stopTask && stopTask.isRunning) [stopTask terminate];
    stopTask = nil;
    [[NSDistributedNotificationCenter defaultCenter] removeObserver:self name:reply object:nil];
    NSInvocation *action = resumeInstall;
    resumeInstall = nil;
    if (!proceed) {
        stoppedDaemonHome = nil;
        NSAlert *alert = [NSAlert new];
        alert.messageText = @"Mavericks Paseo was not updated.";
        alert.informativeText = @"Finish active work and close Paseo and its daemons before trying again.";
        [alert runModal];
        [NSApp terminate:nil];
        return;
    }
    NSUserDefaults *prefs = [NSUserDefaults standardUserDefaults];
    if (client) {
        [prefs setObject:targetVersion forKey:reopen];
        [prefs synchronize];
    } else if (stoppedDaemonHome.length && targetVersion.length) {
        [prefs setObject:targetVersion forKey:restartDaemon];
        [prefs setObject:stoppedDaemonHome forKey:restartDaemonHome];
        [prefs synchronize];
    }
    stoppedDaemonHome = nil;
    [action invoke];
}

- (void)paseoReply:(NSNotification *)note {
    if (![note.object isEqual:ticket] || !resumeInstall || accepted) return;
    if ([note.userInfo[@"allow"] isEqual:@YES]) accepted = YES;
    else [self paseoEnd:NO];
}

- (void)paseoPoll:(NSTimer *)sender {
    (void)sender;
    if ([deadline timeIntervalSinceNow] <= 0) [self paseoEnd:NO];
    else if (stoppingDaemon) {
        if ((!stopTask || !stopTask.isRunning) && idle()) [self paseoEnd:YES];
        else if (stopTask && !stopTask.isRunning && stopTask.terminationStatus != 0) {
            if (!triedKeepFallback) {
                triedKeepFallback = YES;
                if (launchStopDaemon(stoppedDaemonHome, NO)) return;
            }
            [self paseoEnd:NO];
        }
    }
    else if (accepted && client.terminated && idle()) [self paseoEnd:YES];
}

- (void)paseoStopDaemon:(NSString *)home {
    stoppedDaemonHome = [home copy];
    triedKeepFallback = NO;
    if (!launchStopDaemon(home, YES)) {
        [self paseoEnd:NO];
        return;
    }
    stoppingDaemon = YES;
    deadline = [NSDate dateWithTimeIntervalSinceNow:30];
    timer = [NSTimer scheduledTimerWithTimeInterval:0.25 target:self selector:@selector(paseoPoll:)
                                         userInfo:nil repeats:YES];
}

- (BOOL)updater:(id)updater shouldPostponeRelaunchForUpdate:(id)item
                                 untilInvoking:(NSInvocation *)invocation {
    (void)updater;
    if (resumeInstall) return YES;
    [invocation retainArguments];
    resumeInstall = invocation;
    NSUserDefaults *prefs = [NSUserDefaults standardUserDefaults];
    [prefs removeObjectForKey:reopen];
    [prefs removeObjectForKey:restartDaemon];
    [prefs removeObjectForKey:restartDaemonHome];
    [prefs synchronize];
    targetVersion = [[item valueForKey:@"displayVersionString"] copy];
    NSArray *apps = [[NSWorkspace sharedWorkspace].runningApplications
        filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"bundleURL.path == %@", desktop]];
    if (apps.count != 1) {
        if (!apps.count) {
            if (idle()) { resumeInstall = nil; return NO; }
            NSDictionary *status = daemonStatus();
            NSString *home = [status[@"home"] isKindOfClass:[NSString class]] ? status[@"home"] : nil;
            if ([status[@"localDaemon"] isEqual:@"running"] && home.length) {
                [self performSelector:@selector(paseoStopDaemon:) withObject:home afterDelay:0];
                return YES;
            }
        }
        [self performSelector:@selector(paseoDecline) withObject:nil afterDelay:0];
        return YES;
    }
    if (!targetVersion.length) {
        [self performSelector:@selector(paseoDecline) withObject:nil afterDelay:0];
        return YES;
    }
    client = apps.firstObject;
    ticket = [[NSUUID UUID] UUIDString];
    deadline = [NSDate dateWithTimeIntervalSinceNow:150];
    NSDistributedNotificationCenter *center = [NSDistributedNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(paseoReply:) name:reply object:ticket
        suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];
    timer = [NSTimer scheduledTimerWithTimeInterval:0.5 target:self selector:@selector(paseoPoll:)
                                         userInfo:nil repeats:YES];
    [center postNotificationName:@"dev.mavergreen.paseo.prepareUpdate" object:ticket
        userInfo:@{@"pid":@(getpid()), @"target":@(client.processIdentifier)} deliverImmediately:YES];
    return YES;
}
- (void)paseoDecline { [self paseoEnd:NO]; }
@end
