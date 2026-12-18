#import <Cocoa/Cocoa.h>

@interface SUAppcast : NSObject
- (NSArray *)parseAppcastItemsFromXMLData:(NSData *)data error:(NSError **)error;
@end

@interface SUAppcastItem : NSObject
@property(readonly) NSString *displayVersionString, *versionString, *minimumSystemVersion;
@property(readonly) NSURL *fileURL;
@property(readonly) uint64_t contentLength;
@property(readonly) id signatures;
@end

@interface SUPublicKeys : NSObject
- (instancetype)initWithDsa:(NSString *)dsa ed:(NSString *)ed;
@end

@interface SUSignatureVerifier : NSObject
+ (BOOL)validatePath:(NSString *)path withSignatures:(id)signatures withPublicKeys:(SUPublicKeys *)keys;
@end

static NSString *readKey(NSString *file) {
    return [NSString stringWithContentsOfFile:file encoding:NSUTF8StringEncoding error:NULL];
}

static BOOL verifies(NSString *path, id signatures, NSString *key) {
    SUPublicKeys *keys = [[NSClassFromString(@"SUPublicKeys") alloc] initWithDsa:nil ed:key];
    return keys && [NSClassFromString(@"SUSignatureVerifier") validatePath:path
                      withSignatures:signatures withPublicKeys:keys];
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        BOOL fixture = argc == 6;
        if ((!fixture && argc != 4) ||
            fixture != [[NSFileManager defaultManager] fileExistsAtPath:@"PUBLISH_HOLD"]) return 64;
        NSArray *args = [[NSProcessInfo processInfo] arguments];
        NSString *feed = args[1], *pkg = args[2], *version = args[3];
        NSString *app = @"/Library/Application Support/Mavergreen/paseo-updater.app";
        NSString *framework = [app stringByAppendingPathComponent:@"Contents/Frameworks/Sparkle.framework"];
        NSBundle *sparkle = [NSBundle bundleWithPath:framework];
        if (![sparkle load]) {
            NSLog(@"Could not load installed Sparkle framework");
            return 1;
        }
        NSData *data = [NSData dataWithContentsOfFile:feed];
        SUAppcast *parser = [[NSClassFromString(@"SUAppcast") alloc] init];
        NSError *error = nil;
        NSArray *items = data ? [parser parseAppcastItemsFromXMLData:data error:&error] : nil;
        if (items.count != 1) {
            NSLog(@"Expected one Sparkle item in %@, got %lu (%@)", feed, (unsigned long)items.count, error);
            return 1;
        }
        SUAppcastItem *item = items[0];
        NSString *build = [version stringByReplacingOccurrencesOfString:@"-mavericks." withString:@"."];
        NSString *base = fixture ? @"http://127.0.0.1" :
            [@"https://github.com/Mavergreen/paseo/releases/download/" stringByAppendingString:version];
        NSString *url = [NSString stringWithFormat:@"%@/paseo-%@.pkg", base, version];
        NSDictionary *attributes = [[NSFileManager defaultManager] attributesOfItemAtPath:pkg error:NULL];
        if (![item.displayVersionString isEqualToString:version] || ![item.versionString isEqualToString:build] ||
            ![item.minimumSystemVersion isEqualToString:@"10.9.5"] || ![item.fileURL.absoluteString isEqualToString:url] ||
            !item.contentLength || item.contentLength != attributes.fileSize || !item.signatures) {
            NSLog(@"Unexpected Sparkle metadata for %@", version);
            return 1;
        }
        NSString *key = fixture ? readKey(args[4]) : [[NSBundle bundleWithPath:app] objectForInfoDictionaryKey:@"SUPublicEDKey"];
        if (!key.length || !verifies(pkg, item.signatures, key) || verifies(feed, item.signatures, key)) {
            NSLog(@"Sparkle must accept the package and reject other bytes");
            return 1;
        }
        if (fixture) {
            NSString *wrong = readKey(args[5]);
            if (wrong.length != 44 || verifies(pkg, item.signatures, wrong)) {
                NSLog(@"Expected a different public key to fail");
                return 1;
            }
        }
        NSLog(@"PASS installed Sparkle accepted %@ with %@ key and rejected invalid input",
              version, fixture ? @"fixture" : @"installed updater");
    }
    return 0;
}
