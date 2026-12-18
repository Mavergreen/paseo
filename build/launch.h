#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#include <string.h>
#include <errno.h>

static BOOL paseoAcquireLaunch(NSString *resources) {
    NSString *marker = [resources stringByAppendingPathComponent:@".paseo-managed"];
    struct stat info, current;
    if (lstat(marker.fileSystemRepresentation, &info) != 0) {
        if (errno != ENOENT) return NO;
        NSString *ssl = [resources stringByAppendingPathComponent:@"openssl35"];
        NSString *build = [resources stringByAppendingPathComponent:@".paseo-build"];
        return (lstat(ssl.fileSystemRepresentation, &info) == 0 && S_ISDIR(info.st_mode)) ||
               (lstat(build.fileSystemRepresentation, &info) == 0 && S_ISREG(info.st_mode));
    }
    const char *path = [resources stringByAppendingPathComponent:@".launch-ready"].fileSystemRepresentation;
    const char version[] = PASEO_FAMILY_VERSION "\n";
    char observed[sizeof version];
    int fd = open(path, O_RDONLY | O_NOFOLLOW | O_SHLOCK | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) return NO;
    // Keep the shared lock until host exit. Node takes an independent lock.
    return fstat(fd, &info) == 0 && S_ISREG(info.st_mode) && info.st_uid == 0 &&
           !(info.st_mode & 022) && lstat(path, &current) == 0 &&
           current.st_dev == info.st_dev && current.st_ino == info.st_ino &&
           read(fd, observed, sizeof observed) == sizeof version - 1 &&
           !memcmp(observed, version, sizeof version - 1);
}
