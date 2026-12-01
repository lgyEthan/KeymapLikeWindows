#import "Native.h"
#import <IOKit/IOKitLib.h>
#import <IOKit/hidsystem/IOHIDEventSystemClient.h>
#import <IOKit/hidsystem/IOHIDServiceClient.h>
#import <IOKit/hidsystem/IOHIDLib.h>
#import <IOKit/hidsystem/IOHIDShared.h>
#import <IOKit/hid/IOHIDDeviceKeys.h>
#import <IOKit/hid/IOHIDUsageTables.h>
#import <SystemConfiguration/SystemConfiguration.h>
#import <libproc.h>
#import <sys/stat.h>
#import <sys/sysctl.h>
#import <sys/socket.h>
#import <sys/ioctl.h>
#import <net/if.h>
#import <unistd.h>
#import <errno.h>

static NSString *const MapKey = @"UserKeyMapping";
static NSString *const SrcKey = @"HIDKeyboardModifierMappingSrc";
static NSString *const DstKey = @"HIDKeyboardModifierMappingDst";
static NSString *const LinearKey = @"HIDUseLinearScalingMouseAcceleration";

static BOOL bad(NSError **error, NSString *message) {
    if (error) *error = [NSError errorWithDomain:@"KeymapLikeWindows.Native" code:1
                                        userInfo:@{NSLocalizedDescriptionKey: message}];
    return NO;
}

BOOL KLActiveConsoleUser(void) {
    uid_t uid = (uid_t)-1;
    CFStringRef name = SCDynamicStoreCopyConsoleUser(NULL, &uid, NULL);
    if (name) CFRelease(name);
    return uid == getuid() && uid != 0;
}

BOOL KLProcessHasKeyboardAgentLock(pid_t pid, NSString *path) {
    struct stat lock;
    if (pid <= 0 || pid == getpid() || lstat(path.fileSystemRepresentation, &lock) != 0 ||
        !S_ISREG(lock.st_mode) || lock.st_uid != getuid()) return NO;

    char executable[PROC_PIDPATHINFO_MAXSIZE] = {0};
    if (proc_pidpath(pid, executable, sizeof(executable)) <= 0) return NO;
    NSString *name = [NSString stringWithUTF8String:executable];
    if (![name hasSuffix:@".app/Contents/MacOS/KeymapLikeWindows"]) return NO;
    NSString *bundlePath = [[[name stringByDeletingLastPathComponent] stringByDeletingLastPathComponent] stringByDeletingLastPathComponent];
    if (![[NSBundle bundleWithPath:bundlePath].bundleIdentifier isEqualToString:@"com.giyeoklee.keymaplikewindows"]) return NO;

    int length = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, NULL, 0);
    if (length <= 0 || length > 1024 * 1024) return NO;
    NSMutableData *data = [NSMutableData dataWithLength:length];
    length = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, data.mutableBytes, length);
    if (length <= 0) return NO;
    const struct proc_fdinfo *fds = data.bytes;
    for (size_t i = 0; i < (size_t)length / sizeof(*fds); i++) {
        if (fds[i].proc_fdtype != PROX_FDTYPE_VNODE) continue;
        struct vnode_fdinfowithpath file;
        if (proc_pidfdinfo(pid, fds[i].proc_fd, PROC_PIDFDVNODEPATHINFO, &file, sizeof(file)) != sizeof(file)) continue;
        const struct vinfo_stat *owned = &file.pvip.vip_vi.vi_stat;
        if (owned->vst_dev == (uint32_t)lock.st_dev && owned->vst_ino == lock.st_ino) return YES;
    }
    return NO;
}

NSString *KLBootID(NSError **error) {
    char value[128] = {0}; size_t size = sizeof(value);
    if (sysctlbyname("kern.bootsessionuuid", value, &size, NULL, 0) == 0 && size > 1 && size <= sizeof(value)) {
        NSString *result = [NSString stringWithUTF8String:value];
        if ([[NSUUID alloc] initWithUUIDString:result]) return result;
    }
    // No wall-clock-derived guess: a previous boot's registry IDs must never
    // be used to restore a new service. kern.boottime is the native fallback.
    struct timeval boot = {0}; size = sizeof(boot);
    if (sysctlbyname("kern.boottime", &boot, &size, NULL, 0) == 0 && boot.tv_sec > 0)
        return [NSString stringWithFormat:@"boot-%lld-%d", (long long)boot.tv_sec, boot.tv_usec];
    bad(error, @"The current boot session cannot be identified. No keyboard state was changed.");
    return nil;
}

static NSNumber *unsignedNumber(id value) {
    if (![value isKindOfClass:NSNumber.class] || CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID()) return nil;
    const char *kind = [value objCType];
    if (!kind || !strchr("cCsSiIlLqQ", kind[0]) || [value compare:@0] == NSOrderedAscending) return nil;
    return @([value unsignedLongLongValue]);
}

static NSDictionary *readMap(IOHIDServiceClientRef service, NSError **error) {
    id value = CFBridgingRelease(IOHIDServiceClientCopyProperty(service, (__bridge CFStringRef)MapKey));
    if (!value || value == NSNull.null) return @{};
    if (![value isKindOfClass:NSArray.class] || [value count] > 4096) {
        bad(error, @"Unrecognized HID key-map property; no mapping overwritten."); return nil;
    }
    NSMutableDictionary *mapping = [NSMutableDictionary dictionary];
    for (id pair in value) {
        if (![pair isKindOfClass:NSDictionary.class] || [pair count] != 2) {
            bad(error, @"Unrecognized HID mapping entry."); return nil;
        }
        NSNumber *src = unsignedNumber(pair[SrcKey]), *dst = unsignedNumber(pair[DstKey]);
        if (!src || !dst || mapping[src.stringValue]) {
            bad(error, @"Invalid or duplicate HID mapping source."); return nil;
        }
        mapping[src.stringValue] = dst;
    }
    return mapping;
}

static NSString *registryID(IOHIDServiceClientRef service) {
    // This Copy-style property is not needed for registry ID; the Get API
    // returns a borrowed value. Its ID is stable only for this service/boot.
    id value = (__bridge id)IOHIDServiceClientGetRegistryID(service);
    return unsignedNumber(value).stringValue;
}

static NSArray *services(IOHIDEventSystemClientRef client, NSError **error) {
    if (!client) { bad(error, @"HID event system is not accessible in this session."); return nil; }
    NSArray *all = CFBridgingRelease(IOHIDEventSystemClientCopyServices(client));
    if (![all isKindOfClass:NSArray.class] || all.count == 0) {
        bad(error, @"No HID event-system services are visible. Use the app in your active desktop session and follow any macOS permission request.");
        return nil;
    }
    return all;
}

NSArray *KLKeyboardServices(NSError **error) {
    IOHIDEventSystemClientRef client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault);
    NSArray *all = services(client, error);
    NSMutableArray *result = all ? [NSMutableArray array] : nil;
    NSMutableSet *ids = [NSMutableSet set];
    for (id object in all) {
        IOHIDServiceClientRef service = (__bridge IOHIDServiceClientRef)object;
        if (!IOHIDServiceClientConformsTo(service, kHIDPage_GenericDesktop, kHIDUsage_GD_Keyboard)) continue;
        NSString *identifier = registryID(service);
        NSDictionary *mapping = readMap(service, error);
        if (!identifier || [ids containsObject:identifier] || !mapping) {
            if (!identifier || [ids containsObject:identifier]) bad(error, @"Ambiguous keyboard service identity.");
            result = nil; break;
        }
        [ids addObject:identifier];
        id product = CFBridgingRelease(IOHIDServiceClientCopyProperty(service, CFSTR("Product")));
        NSMutableDictionary *keyboard = [@{@"id": identifier, @"mapping": mapping,
                                            @"name": [product isKindOfClass:NSString.class] ? product : @"Keyboard"} mutableCopy];
        id builtIn = CFBridgingRelease(IOHIDServiceClientCopyProperty(service, CFSTR(kIOHIDBuiltInKey)));
        if ([builtIn isKindOfClass:NSNumber.class]) keyboard[@"builtIn"] = builtIn;
        NSNumber *vendor = unsignedNumber(CFBridgingRelease(IOHIDServiceClientCopyProperty(service, CFSTR(kIOHIDVendorIDKey))));
        NSNumber *productID = unsignedNumber(CFBridgingRelease(IOHIDServiceClientCopyProperty(service, CFSTR(kIOHIDProductIDKey))));
        if (vendor.unsignedLongLongValue && productID.unsignedLongLongValue) {
            keyboard[@"modelID"] = [NSString stringWithFormat:@"%@:%@", vendor, productID];
        }
        [result addObject:keyboard];
    }
    if (client) CFRelease(client);
    return result;
}

BOOL KLWriteKeyboard(NSString *identifier, NSDictionary *expected, NSDictionary *desired, BOOL *attempted, NSError **error) {
    *attempted = NO;
    if (!KLActiveConsoleUser()) return bad(error, @"Keyboard changes are limited to the active console user.");
    if (desired.count > 4096 || expected.count > 4096) return bad(error, @"Invalid HID mapping size.");
    NSMutableArray *pairs = [NSMutableArray arrayWithCapacity:desired.count];
    for (NSString *key in [[desired allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
        if (![key isKindOfClass:NSString.class] || key.length == 0) return bad(error, @"Invalid HID source.");
        NSScanner *scanner = [NSScanner scannerWithString:key]; scanner.charactersToBeSkipped = nil;
        unsigned long long source = 0;
        if (![scanner scanUnsignedLongLong:&source] || !scanner.isAtEnd || ![key isEqual:[@(source) stringValue]]) return bad(error, @"Invalid HID source.");
        NSNumber *dst = unsignedNumber(desired[key]);
        if (!dst) return bad(error, @"Invalid HID destination.");
        [pairs addObject:@{SrcKey: @(source), DstKey: dst}];
    }
    IOHIDEventSystemClientRef client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault);
    NSArray *all = services(client, error);
    BOOL ok = NO, found = NO;
    for (id object in all) {
        IOHIDServiceClientRef service = (__bridge IOHIDServiceClientRef)object;
        if (!IOHIDServiceClientConformsTo(service, kHIDPage_GenericDesktop, kHIDUsage_GD_Keyboard) || ![registryID(service) isEqual:identifier]) continue;
        found = YES;
        NSDictionary *live = readMap(service, error);
        if (!live) break;
        if (![live isEqual:expected]) { bad(error, @"A keyboard mapping changed independently before the write. Please retry."); break; }
        *attempted = YES;
        if (!IOHIDServiceClientSetProperty(service, (__bridge CFStringRef)MapKey, (__bridge CFArrayRef)pairs)) {
            bad(error, @"macOS declined the keyboard mapping. Use your active desktop session and follow permission or IT guidance."); break;
        }
        // Give the service a short opportunity to publish its readback.
        for (int retry = 0; retry < 10; retry++) {
            NSDictionary *after = readMap(service, error);
            if (after && [after isEqual:desired]) { ok = YES; break; }
            [NSThread sleepForTimeInterval:0.08];
        }
        if (!ok) bad(error, @"Keyboard write could not be verified. Recovery information was retained.");
        break;
    }
    if (all && !found) bad(error, @"Keyboard was disconnected before the write. Please retry.");
    if (client) CFRelease(client);
    return ok;
}

static NSDictionary *mouseParameters(void) {
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"));
    if (!service) return nil;
    NSDictionary *p = CFBridgingRelease(IORegistryEntryCreateCFProperty(service, CFSTR("HIDParameters"), kCFAllocatorDefault, 0));
    IOObjectRelease(service);
    return [p isKindOfClass:NSDictionary.class] ? p : nil;
}

NSNumber *KLLinearMouse(NSError **error) {
    id value = mouseParameters()[LinearKey];
    if (![value isKindOfClass:NSNumber.class] || !([value isEqual:@0] || [value isEqual:@1])) return nil;
    return @([value intValue]);
}

BOOL KLSetLinearMouse(NSInteger value, NSError **error) {
    if (!KLActiveConsoleUser() || (value != 0 && value != 1)) return bad(error, @"Invalid or inactive mouse setting request.");
    NSDictionary *before = mouseParameters();
    if (!KLLinearMouse(error)) return bad(error, @"The live mouse-only acceleration setting is unavailable.");
    io_service_t s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"));
    if (!s) return bad(error, @"IOHIDSystem is unavailable.");
    io_connect_t connection = 0;
    kern_return_t rc = IOServiceOpen(s, mach_task_self(), kIOHIDParamConnectType, &connection);
    IOObjectRelease(s);
    if (rc == KERN_SUCCESS) {
        rc = IOHIDSetCFTypeParameter(connection, (__bridge CFStringRef)LinearKey, (__bridge CFTypeRef)@(value));
        IOServiceClose(connection);
    }
    if (rc != KERN_SUCCESS) return bad(error, [NSString stringWithFormat:@"Live mouse setting declined (0x%x).", rc]);
    NSDictionary *after = mouseParameters();
    if (!after || ![after[LinearKey] isEqual:@(value)]) return bad(error, @"Live mouse readback did not match.");
    for (NSString *key in @[@"HIDMouseAcceleration", @"HIDTrackpadAcceleration", @"HIDPointerAcceleration", @"HIDKeyboardModifierMappingPairs"])
        if ((before[key] || after[key]) && ![before[key] isEqual:after[key]]) return bad(error, [@"Unexpected concurrent change to " stringByAppendingString:key]);
    return YES;
}

NSNumber *KLAWDLSwitch(void) {
    int fd = socket(AF_INET, SOCK_DGRAM, 0);
    if (fd < 0) return nil;
    struct ifreq request = {0}; strlcpy(request.ifr_name, "awdl0", sizeof(request.ifr_name));
    BOOL available = ioctl(fd, SIOCGIFFLAGS, &request) == 0;
    close(fd);
    return available ? @((request.ifr_flags & IFF_UP) != 0) : nil;
}

// Watch the published event service, whose registry ID identifies the mapping.
// A USB or Bluetooth transport can arrive well before its event driver is ready.
@interface KLDeviceWatcher : NSObject
@property IONotificationPortRef port;
@property io_iterator_t added, removed;
@property (copy) void (^callback)(void);
@end
@implementation KLDeviceWatcher
- (void)dealloc {
    if (_added) IOObjectRelease(_added);
    if (_removed) IOObjectRelease(_removed);
    if (_port) IONotificationPortDestroy(_port);
}
@end

static BOOL drain(io_iterator_t iterator) {
    BOOL any = NO; io_object_t item;
    while ((item = IOIteratorNext(iterator))) { any = YES; IOObjectRelease(item); }
    return any;
}
static void changed(void *context, io_iterator_t iterator) {
    KLDeviceWatcher *watcher = (__bridge KLDeviceWatcher *)context;
    if (drain(iterator) && watcher.callback) watcher.callback();
}
NSObject *KLWatchHIDDevices(void (^callback)(void)) {
    KLDeviceWatcher *watcher = [KLDeviceWatcher new]; watcher.callback = callback;
    watcher.port = IONotificationPortCreate(kIOMainPortDefault);
    if (!watcher.port) return nil;
    IONotificationPortSetDispatchQueue(watcher.port, dispatch_get_main_queue());
    io_iterator_t added = 0, removed = 0;
    kern_return_t rc = IOServiceAddMatchingNotification(watcher.port, kIOFirstMatchNotification,
        IOServiceMatching("IOHIDEventService"), changed, (__bridge void *)watcher, &added);
    watcher.added = added;
    if (rc != KERN_SUCCESS) return nil;
    drain(added);
    rc = IOServiceAddMatchingNotification(watcher.port, kIOTerminatedNotification,
        IOServiceMatching("IOHIDEventService"), changed, (__bridge void *)watcher, &removed);
    watcher.removed = removed;
    if (rc != KERN_SUCCESS) return nil;
    drain(removed);
    return watcher;
}
