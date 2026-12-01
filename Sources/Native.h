#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// These are property operations, not event capture. No virtual HID device or
// input-monitoring event tap is installed.
FOUNDATION_EXPORT NSArray<NSDictionary<NSString *, id> *> * _Nullable KLKeyboardServices(NSError **error);
FOUNDATION_EXPORT BOOL KLWriteKeyboard(NSString *registryID, NSDictionary<NSString *, NSNumber *> *expected,
                                      NSDictionary<NSString *, NSNumber *> *desired, BOOL *attempted, NSError **error);
FOUNDATION_EXPORT NSString * _Nullable KLBootID(NSError **error);
FOUNDATION_EXPORT BOOL KLActiveConsoleUser(void);
FOUNDATION_EXPORT BOOL KLProcessHasKeyboardAgentLock(pid_t pid, NSString *path);
FOUNDATION_EXPORT NSNumber * _Nullable KLLinearMouse(NSError **error);
FOUNDATION_EXPORT BOOL KLSetLinearMouse(NSInteger value, NSError **error);
FOUNDATION_EXPORT NSNumber * _Nullable KLAWDLSwitch(void);
FOUNDATION_EXPORT NSObject * _Nullable KLWatchHIDDevices(void (^callback)(void));

NS_ASSUME_NONNULL_END
