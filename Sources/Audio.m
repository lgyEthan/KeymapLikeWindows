#import <Foundation/Foundation.h>
#import <AVFAudio/AVFAudio.h>
#import <CoreAudio/CoreAudio.h>
#import <AudioUnit/AudioUnit.h>
#import <CommonCrypto/CommonDigest.h>
#include <signal.h>
#include <unistd.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <stdatomic.h>

/* Optional output-only guard, derived from the supplied version 1 helper.
   It does not capture/monitor microphone audio, change output routes or codec,
   create process taps or aggregate devices, or run outside Game mode. */
static volatile sig_atomic_t stopRequested;
static AVAudioEngine *engine;
static AVAudioSourceNode *source;
static AudioDeviceID held;
static atomic_ulong rendered;
static NSString *statePath, *statusPath, *token;
static NSString *lastError;
static NSDictionary *lastStatus;

static void stopSignal(int sig) { stopRequested = 1; }
static UInt32 number(AudioObjectID d, AudioObjectPropertySelector selector) {
    UInt32 value = 0, size = sizeof(value);
    AudioObjectPropertyAddress address = {selector, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
    return AudioObjectGetPropertyData(d, &address, 0, NULL, &size, &value) ? 0 : value;
}
static NSString *string(AudioObjectID d, AudioObjectPropertySelector selector) {
    CFStringRef value = NULL; UInt32 size = sizeof(value);
    AudioObjectPropertyAddress address = {selector, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
    if (AudioObjectGetPropertyData(d, &address, 0, NULL, &size, &value)) return @"";
    return CFBridgingRelease(value) ?: @"";
}
static double rate(AudioObjectID d) {
    Float64 value = 0; UInt32 size = sizeof(value);
    AudioObjectPropertyAddress a = {kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
    return AudioObjectGetPropertyData(d, &a, 0, NULL, &size, &value) ? 0 : value;
}
static int channels(AudioObjectID d, AudioObjectPropertyScope scope) {
    UInt32 size = 0;
    AudioObjectPropertyAddress a = {kAudioDevicePropertyStreamConfiguration, scope, kAudioObjectPropertyElementMain};
    if (AudioObjectGetPropertyDataSize(d, &a, 0, NULL, &size) || size > 1048576) return -1;
    AudioBufferList *list = calloc(1, MAX(size, (UInt32)sizeof(AudioBufferList)));
    if (!list) return -1;
    OSStatus rc = AudioObjectGetPropertyData(d, &a, 0, NULL, &size, list);
    int count = 0;
    if (!rc) {
        if (list->mNumberBuffers > (size - MIN(size, (UInt32)offsetof(AudioBufferList, mBuffers))) / sizeof(AudioBuffer)) rc = -1;
        else for (UInt32 i = 0; i < list->mNumberBuffers; i++) count += list->mBuffers[i].mNumberChannels;
    }
    free(list); return rc ? -1 : count;
}
static AudioDeviceID defaultOutput(void) { return number(kAudioObjectSystemObject, kAudioHardwarePropertyDefaultOutputDevice); }
static BOOL eligible(AudioDeviceID d) {
    if (!d || !number(d, kAudioDevicePropertyDeviceIsAlive) || number(d, kAudioDevicePropertyTransportType) != kAudioDeviceTransportTypeBluetooth) return NO;
    if (channels(d, kAudioObjectPropertyScopeOutput) < 2 || channels(d, kAudioObjectPropertyScopeInput) != 0) return NO;
    return [string(d, kAudioObjectPropertyName) rangeOfString:@"AirPods" options:NSCaseInsensitiveSearch].location != NSNotFound;
}
static BOOL gameActive(void) {
    NSData *data = [NSData dataWithContentsOfFile:statePath];
    if (!data || data.length > 32 * 1024 * 1024) return NO;
    id wrapper = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![wrapper isKindOfClass:NSDictionary.class] || ![wrapper[@"payload"] isKindOfClass:NSString.class] || ![wrapper[@"sha256"] isKindOfClass:NSString.class]) return NO;
    NSData *payload = [[NSData alloc] initWithBase64EncodedString:wrapper[@"payload"] options:0];
    if (!payload || payload.length > UINT32_MAX) return NO;
    unsigned char digest[CC_SHA256_DIGEST_LENGTH]; CC_SHA256(payload.bytes, (CC_LONG)payload.length, digest);
    NSMutableString *hex = [NSMutableString stringWithCapacity:64];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [hex appendFormat:@"%02x", digest[i]];
    if (![hex isEqual:wrapper[@"sha256"]]) return NO;
    id state = [NSJSONSerialization JSONObjectWithData:payload options:0 error:nil];
    if (![state isKindOfClass:NSDictionary.class]) return NO;
    id audio = state[@"audio"];
    return [audio isKindOfClass:NSDictionary.class] && [state[@"mode"] isEqual:@"game"] &&
        [@[@"entering", @"stable"] containsObject:state[@"phase"]] && [audio[@"token"] isEqual:token];
}
static void publish(NSString *state, BOOL running) {
    NSDictionary *base = @{@"token": token, @"pid": @(getpid()), @"running": @(running), @"state": state,
        @"output": string(defaultOutput(), kAudioObjectPropertyName), @"error": lastError ?: NSNull.null};
    // Do not write a log/status file continuously while the game runs.
    if ([base isEqual:lastStatus]) return;
    lastStatus = base;
    NSMutableDictionary *value = [base mutableCopy]; value[@"render_callbacks"] = @(atomic_load(&rendered));
    NSData *data = [NSJSONSerialization dataWithJSONObject:value options:NSJSONWritingSortedKeys error:nil];
    [data writeToFile:statusPath options:NSDataWritingAtomic error:nil]; chmod(statusPath.fileSystemRepresentation, 0600);
}
static void releaseOutput(void) {
    if (engine) { [engine stop]; [engine reset]; }
    engine = nil; source = nil; held = 0;
}
static BOOL acquire(AudioDeviceID d) {
    if (!eligible(d) || d != defaultOutput()) return NO;
    double r = rate(d); if (r <= 0) return NO;
    @try {
        engine = [AVAudioEngine new];
        AudioUnit unit = engine.outputNode.audioUnit;
        OSStatus rc = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &d, sizeof(d));
        if (rc) { lastError = [NSString stringWithFormat:@"Output binding failed: %d", (int)rc]; releaseOutput(); return NO; }
        AVAudioFormat *format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:r channels:2];
        source = [[AVAudioSourceNode alloc] initWithFormat:format renderBlock:^OSStatus(BOOL *silent, const AudioTimeStamp *stamp, AVAudioFrameCount frames, AudioBufferList *buffers) {
            *silent = YES;
            for (UInt32 i = 0; i < buffers->mNumberBuffers; i++) if (buffers->mBuffers[i].mData) memset(buffers->mBuffers[i].mData, 0, buffers->mBuffers[i].mDataByteSize);
            atomic_fetch_add_explicit(&rendered, 1, memory_order_relaxed); return 0;
        }];
        [engine attachNode:source]; [engine connect:source to:engine.outputNode format:format]; [engine prepare];
        NSError *error = nil;
        if (![engine startAndReturnError:&error]) { lastError = error.localizedDescription ?: @"Audio start failed"; releaseOutput(); return NO; }
        if (defaultOutput() != d) { releaseOutput(); return NO; }
        held = d; lastError = nil; return YES;
    } @catch (NSException *e) { lastError = e.reason; releaseOutput(); return NO; }
}

int main(int argc, char **argv) { @autoreleasepool {
    if (argc != 5 || strcmp(argv[1], "guard")) return 2;
    statePath = @(argv[2]); token = @(argv[3]); statusPath = @(argv[4]);
    if (!gameActive() || ![[NSUUID alloc] initWithUUIDString:token]) return 0;
    umask(0077); (void)setsid();
    NSString *lock = [statusPath stringByAppendingString:@".lock"];
    int fd = open(lock.fileSystemRepresentation, O_CREAT | O_RDWR | O_NOFOLLOW, 0600);
    struct stat st;
    if (fd < 0 || fstat(fd, &st) || !S_ISREG(st.st_mode) || st.st_uid != getuid() || flock(fd, LOCK_EX | LOCK_NB)) return 1;
    signal(SIGTERM, stopSignal); signal(SIGINT, stopSignal); signal(SIGHUP, stopSignal);
    double nextAttempt = 0; publish(@"waiting", YES);
    while (!stopRequested && gameActive()) { @autoreleasepool {
        AudioDeviceID device = defaultOutput();
        if (engine && (device != held || !eligible(device))) releaseOutput();
        double now = CFAbsoluteTimeGetCurrent();
        if (!engine && eligible(device) && now >= nextAttempt) if (!acquire(device)) nextAttempt = now + 30;
        publish(engine ? @"active" : lastError ? @"waiting-after-error" : @"waiting", YES);
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.75]];
    } }
    releaseOutput(); publish(@"released", NO); close(fd); return 0;
} }
