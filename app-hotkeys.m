#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

// Slots are zero-based. The tenth pinned app uses the 0 key.
static const UInt32 codes[] = {
    kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
    kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9, kVK_ANSI_0
};
enum { slotCount = sizeof(codes) / sizeof(codes[0]) };
static EventHotKeyRef registrations[slotCount];
static BOOL down[slotCount];
static NSUInteger lastPress;

// The event handler and the cache swap both run on the main thread.
static NSArray<NSDictionary *> *slots;

static NSArray<NSDictionary *> *readDock(NSURL *file) {
    NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfURL:file error:NULL];
    NSArray *tiles = prefs[@"persistent-apps"];
    if (![tiles isKindOfClass:NSArray.class]) return nil;

    NSMutableArray *apps = [NSMutableArray arrayWithCapacity:slotCount];
    for (id tile in tiles) {
        if (![tile isKindOfClass:NSDictionary.class] || ![tile[@"tile-type"] isEqual:@"file-tile"])
            continue;
        id data = tile[@"tile-data"];
        if (![data isKindOfClass:NSDictionary.class]) continue;
        NSString *bundle = data[@"bundle-identifier"];
        if (![bundle isKindOfClass:NSString.class] || !bundle.length ||
            [bundle isEqualToString:@"com.apple.finder"]) continue;

        NSURL *url = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:bundle];
        // A missing app keeps its slot so later shortcuts never shift unexpectedly.
        [apps addObject:url ? @{@"id": bundle, @"url": url} : @{@"id": bundle}];
        if (apps.count == slotCount) break;
    }
    return [apps copy];
}

static void applyDock(NSArray<NSDictionary *> *apps) {
    if (slots && [apps isEqualToArray:slots]) return;
    slots = apps;
    unsigned registered = 0;
    for (UInt32 i = 0; i < slotCount; i++) {
        if (i >= slots.count || !slots[i][@"url"]) {
            if (registrations[i]) UnregisterEventHotKey(registrations[i]);
            registrations[i] = NULL;
            down[i] = NO;
            continue;
        }
        if (!registrations[i]) {
            OSStatus result = RegisterEventHotKey(codes[i], optionKey,
                (EventHotKeyID){'ApHK', i}, GetApplicationEventTarget(),
                kEventHotKeyExclusive, &registrations[i]);
            if (result != noErr) {
                registrations[i] = NULL;
                fprintf(stderr, "Option-%u registration failed: %d\n", (i + 1) % 10, (int)result);
                continue;
            }
        }
        registered++;
    }
    fprintf(stderr, "Registered %u of %lu Dock shortcuts\n", registered, slots.count);
}

// Only the serial Dock queue accesses this state. The last valid mapping
// stays active while a replacement plist is missing or incomplete.
static struct stat loadedVersion;
static BOOL hasVersion;

static void reloadDock(NSURL *file, dispatch_queue_t queue) {
    static dispatch_source_t source;
    hasVersion = NO;
    if (source) {
        dispatch_source_cancel(source);
        source = nil;
    }
    int fd = open(file.fileSystemRepresentation, O_EVTONLY | O_CLOEXEC);
    if (fd < 0) return;
    source = dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE, fd,
        DISPATCH_VNODE_WRITE | DISPATCH_VNODE_DELETE | DISPATCH_VNODE_LINK |
        DISPATCH_VNODE_RENAME | DISPATCH_VNODE_REVOKE, queue);
    if (!source) {
        close(fd);
        fprintf(stderr, "Cannot monitor Dock preferences\n");
        exit(1);
    }
    dispatch_source_set_cancel_handler(source, ^{ close(fd); });
    dispatch_source_set_event_handler(source, ^{ reloadDock(file, queue); });
    dispatch_resume(source);

    // Record the watched descriptor, not a path that may already point elsewhere.
    if (fstat(fd, &loadedVersion) != 0) return;
    NSArray *apps = readDock(file);
    if (!apps) return;
    hasVersion = YES;
    dispatch_async(dispatch_get_main_queue(), ^{ applyDock(apps); });
}

// A vnode watch can stay attached to an obsolete file after atomic replacement.
// One independent metadata check recovers even if no event reaches the watcher.
static void watchDock(NSURL *file, dispatch_queue_t queue) {
    struct stat current;
    if (!hasVersion || stat(file.fileSystemRepresentation, &current) != 0 ||
        current.st_dev != loadedVersion.st_dev || current.st_ino != loadedVersion.st_ino ||
        current.st_size != loadedVersion.st_size ||
        current.st_mtimespec.tv_sec != loadedVersion.st_mtimespec.tv_sec ||
        current.st_mtimespec.tv_nsec != loadedVersion.st_mtimespec.tv_nsec) {
        reloadDock(file, queue);
    }
    int64_t delay = (hasVersion ? 3 : 1) * NSEC_PER_SEC;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, delay), queue, ^{
        watchDock(file, queue);
    });
}

// AppKit can update visibility asynchronously. Never retry an obsolete request.
static void hideFront(NSRunningApplication *app, NSUInteger press, BOOL retry) {
    BOOL accepted = [app hide];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 180 * NSEC_PER_MSEC),
                   dispatch_get_main_queue(), ^{
        if (press != lastPress || app.terminated || app.hidden ||
            NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier != app.processIdentifier)
            return;
        if (retry && !accepted) hideFront(app, press, NO);
        else NSLog(@"App still active after hide request");
    });
}

static OSStatus handleHotkey(EventHandlerCallRef next, EventRef event, void *context) {
    EventHotKeyID key;
    if (GetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID,
                          NULL, sizeof(key), NULL, &key) ||
        key.signature != 'ApHK' || key.id >= slotCount || !registrations[key.id])
        return eventNotHandledErr;
    if (GetEventKind(event) == kEventHotKeyReleased) {
        down[key.id] = NO;
        return noErr;
    }
    if (down[key.id]) return noErr;
    down[key.id] = YES;
    lastPress++;
    NSDictionary *slot = slots[key.id];
    NSString *target = slot[@"id"];
    NSWorkspace *workspace = NSWorkspace.sharedWorkspace;
    NSRunningApplication *front = workspace.frontmostApplication;
    if ([target isEqualToString:front.bundleIdentifier]) {
        hideFront(front, lastPress, YES);
        return noErr;
    }
    NSURL *url = slot[@"url"];
    NSWorkspaceOpenConfiguration *config = [NSWorkspaceOpenConfiguration configuration];
    config.activates = YES;
    [workspace openApplicationAtURL:url configuration:config
        completionHandler:^(NSRunningApplication *app, NSError *error) {
            if (error) NSLog(@"Cannot open %@: %@",target,error.localizedDescription);
        }];
    return noErr;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSURL *file = [NSURL fileURLWithPath:[NSHomeDirectory()
            stringByAppendingPathComponent:@"Library/Preferences/com.apple.dock.plist"]];
        if (argc == 2 && !strcmp(argv[1], "--list")) {
            NSArray *apps = readDock(file);
            if (!apps) { fprintf(stderr, "Cannot read Dock preferences\n"); return 1; }
            for (NSUInteger i = 0; i < apps.count; i++)
                printf("Option-%lu  %s\n", (i + 1) % 10, [apps[i][@"id"] UTF8String]);
            return 0;
        }
        if (argc != 1) { fprintf(stderr, "usage: app-hotkeys [--list]\n"); return 64; }
        [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyProhibited];
        EventTypeSpec events[] = { {kEventClassKeyboard,kEventHotKeyPressed},
                                   {kEventClassKeyboard,kEventHotKeyReleased} };
        if (InstallApplicationEventHandler(handleHotkey, 2, events, NULL, NULL)) return 1;
        dispatch_queue_t queue = dispatch_queue_create("local.app-hotkeys.dock", DISPATCH_QUEUE_SERIAL);
        dispatch_async(queue, ^{ watchDock(file, queue); });
        fprintf(stderr, "Accessibility=%d InputMonitoring=%d\n",
                AXIsProcessTrusted(), CGPreflightListenEventAccess());
        [NSApp run];
    }
    return 0;
}
