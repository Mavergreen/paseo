#import <Cocoa/Cocoa.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/file.h>

@interface MavericksUpdaterDelegate : NSObject
@end

static NSString *const desktop = @"/Applications/Mavericks Paseo.app";
static NSString *const reply = @"dev.mavergreen.paseo.updateAnswer";
static NSString *const reopen = @"PaseoReopenVersion";
static NSInvocation *resumeInstall;
static NSRunningApplication *client;
static NSString *ticket, *targetVersion;
static NSTimer *timer;
static NSDate *deadline;
static BOOL accepted;

static BOOL idle(void) {
    int fd = open([desktop stringByAppendingPathComponent:@"Contents/Resources/.launch-ready"].fileSystemRepresentation, O_RDONLY | O_NOFOLLOW | O_NONBLOCK);
    if (fd < 0) return NO;
    BOOL ok = flock(fd, LOCK_EX | LOCK_NB) == 0;
    close(fd);
    return ok;
}

@implementation MavericksUpdaterDelegate (Paseo)
- (void)paseoEnd:(BOOL)proceed {
    [timer invalidate];
    timer = nil;
    [[NSDistributedNotificationCenter defaultCenter] removeObserver:self name:reply object:nil];
    NSInvocation *action = resumeInstall;
    resumeInstall = nil;
    if (!proceed) {
        NSAlert *alert = [NSAlert new];
        alert.messageText = @"Mavericks Paseo was not updated.";
        alert.informativeText = @"Finish active work and close Paseo and its daemons before trying again.";
        [alert runModal];
        [NSApp terminate:nil];
        return;
    }
    if (client) {
        NSUserDefaults *prefs = [NSUserDefaults standardUserDefaults];
        [prefs setObject:targetVersion forKey:reopen];
        [prefs synchronize];
    }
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
    else if (accepted && client.terminated && idle()) [self paseoEnd:YES];
}

- (BOOL)updater:(id)updater shouldPostponeRelaunchForUpdate:(id)item
                                 untilInvoking:(NSInvocation *)invocation {
    (void)updater;
    if (resumeInstall) return YES;
    [invocation retainArguments];
    resumeInstall = invocation;
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:reopen];
    [[NSUserDefaults standardUserDefaults] synchronize];
    NSArray *apps = [[NSWorkspace sharedWorkspace].runningApplications
        filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"bundleURL.path == %@", desktop]];
    if (apps.count != 1) {
        if (!apps.count && idle()) { resumeInstall = nil; return NO; }
        [self performSelector:@selector(paseoDecline) withObject:nil afterDelay:0];
        return YES;
    }
    targetVersion = [[item valueForKey:@"displayVersionString"] copy];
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
