- (void)paseoPrepare:(NSNotification *)note {
    if (_paseoTicket && ![self paseoValid:_paseoTicket]) {
        [_paseoTicket release];
        _paseoTicket = nil;
        [_paseoSender release];
        _paseoSender = nil;
    }
    NSNumber *pid = [note.userInfo objectForKey:@"pid"];
    if (_quitting || _paseoWaitingForQuit || _paseoTicket ||
        ![[note.userInfo objectForKey:@"target"] isEqual:@([[NSProcessInfo processInfo] processIdentifier])] ||
        ![note.object isKindOfClass:[NSString class]] || [note.object length] != 36 ||
        ![pid isKindOfClass:[NSNumber class]]) return;
    NSRunningApplication *sender = [NSRunningApplication runningApplicationWithProcessIdentifier:pid.intValue];
    if (![sender.bundleURL.path isEqualToString:@PASEO_UPDATER_PATH]) return;
    _paseoSender = [sender retain];
    _paseoTicket = [note.object copy];
    _paseoDeadline = [NSDate timeIntervalSinceReferenceDate] + 100;
    [NSApp activateIgnoringOtherApps:YES];
    [_channel emit:@"app.prepareUpdate" payload:@{@"ticket":_paseoTicket}];
}

- (BOOL)paseoValid:(NSString *)ticket {
    return !_quitting && !_paseoWaitingForQuit && [_paseoTicket isEqual:ticket] &&
           !_paseoSender.terminated && [NSDate timeIntervalSinceReferenceDate] < _paseoDeadline;
}

- (BOOL)paseoReply:(NSDictionary *)payload {
    if (![_paseoTicket isEqual:payload[@"ticket"]]) return NO;
    BOOL ok = [self paseoValid:_paseoTicket] && [payload[@"allow"] boolValue];
    [[NSDistributedNotificationCenter defaultCenter]
        postNotificationName:@"dev.mavergreen.paseo.updateAnswer" object:_paseoTicket
        userInfo:@{@"allow":@(ok)} deliverImmediately:YES];
    [_paseoTicket release];
    _paseoTicket = nil;
    [_paseoSender release];
    _paseoSender = nil;
    return ok;
}
