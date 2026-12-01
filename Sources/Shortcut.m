#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#include <unistd.h>

static OSStatus shortcutPressed(EventHandlerCallRef next, EventRef event, void *context) {
    const char pressed = 'P';
    if (write(STDOUT_FILENO, &pressed, 1) != 1) _exit(EXIT_FAILURE);
    return noErr;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 2) return EXIT_FAILURE;
        UInt32 modifiers = (UInt32)strtoul(argv[1], NULL, 10);
        if (modifiers != (controlKey | optionKey) && modifiers != (cmdKey | optionKey) &&
            modifiers != (cmdKey | controlKey)) return EXIT_FAILURE;

        // Carbon hotkeys need the application event dispatcher. This executable
        // is not a bundle's main executable, so it does not claim the UI's identity.
        NSApplication *application = NSApplication.sharedApplication;
        [application setActivationPolicy:NSApplicationActivationPolicyProhibited];

        EventTypeSpec event = {kEventClassKeyboard, kEventHotKeyPressed};
        EventTargetRef target = GetApplicationEventTarget();
        if (InstallEventHandler(target, shortcutPressed, 1, &event, NULL, NULL) != noErr) return EXIT_FAILURE;
        EventHotKeyRef registration = NULL;
        EventHotKeyID id = {0x4B4C5732, 1};
        if (RegisterEventHotKey(kVK_ANSI_G, modifiers, id, target,
                                kEventHotKeyExclusive, &registration) != noErr) return EXIT_FAILURE;

        // The worker holds the other end of stdin open. Exit on EOF even if
        // the worker was replaced during an update or stopped unexpectedly.
        dispatch_source_t parent = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, STDIN_FILENO, 0,
                                                          dispatch_get_main_queue());
        dispatch_source_set_event_handler(parent, ^{
            if (dispatch_source_get_data(parent) == 0) _exit(EXIT_SUCCESS);
        });
        dispatch_resume(parent);
        const char registered = 'R';
        if (write(STDOUT_FILENO, &registered, 1) != 1) return EXIT_FAILURE;
        [application run];
        UnregisterEventHotKey(registration);
        return EXIT_SUCCESS;
    }
}
