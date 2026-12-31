// The focused field of the app in front, and the elements near it. The Swift
// references are FocusWatcher, AXTreeReader, and ScreenContextReader.
#import "ax.h"
#import "bridge.h"
#import "input_method.h"
#import <AppKit/AppKit.h>

static NSDictionary *app_value(NSRunningApplication *app) {
    if (!app) return nil;
    return @{
        @"pid": @(app.processIdentifier),
        @"name": mac_value(app.localizedName),
        @"bundle": mac_value(app.bundleIdentifier),
    };
}

static bool is_other(NSRunningApplication *app) {
    return app && app.processIdentifier != getpid();
}

static id app_element(pid_t pid) {
    return CFBridgingRelease(AXUIElementCreateApplication(pid));
}

/// The focused element, asked of the app in front first. The system-wide
/// element gives nothing when the key window and the app in front disagree.
static id focused_element(void) {
    NSRunningApplication *app = NSWorkspace.sharedWorkspace.frontmostApplication;
    if (is_other(app)) {
        id element = ax_element((__bridge AXUIElementRef)app_element(app.processIdentifier), kAXFocusedUIElementAttribute);
        if (element) return element;
    }
    // Our own panel never takes focus, but the menu bar item can.
    id system = CFBridgingRelease(AXUIElementCreateSystemWide());
    id element = ax_element((__bridge AXUIElementRef)system, kAXFocusedUIElementAttribute);
    pid_t pid = getpid();
    if (element) AXUIElementGetPid((__bridge AXUIElementRef)element, &pid);
    return pid == getpid() ? nil : element;
}

/// The editable area that holds the element. In a web editor, the focus can
/// be on an element inside the area, and only the area gives the text.
static id editable_area(id focused) {
    AXUIElementRef element = (__bridge AXUIElementRef)focused;
    if (ax_is_settable(element, kAXValueAttribute)
        && ![ax_string(element, kAXRoleAttribute) isEqual:(__bridge id)kAXGroupRole]) return focused;
    return ax_element(element, CFSTR("AXEditableAncestor")) ?: focused;
}

// MARK: - The text of a field

static id marker_range(AXUIElementRef element, CFStringRef attribute, id marker) {
    id value = marker ? ax_value_for(element, attribute, (__bridge CFTypeRef)marker) : ax_value(element, attribute);
    return value && CFGetTypeID((__bridge CFTypeRef)value) == AXTextMarkerRangeGetTypeID() ? value : nil;
}

static id marker(AXUIElementRef element, CFStringRef attribute) {
    id value = ax_value(element, attribute);
    return value && CFGetTypeID((__bridge CFTypeRef)value) == AXTextMarkerGetTypeID() ? value : nil;
}

static id marker_start(id range) {
    return CFBridgingRelease(AXTextMarkerRangeCopyStartMarker((__bridge AXTextMarkerRangeRef)range));
}

static id marker_end(id range) {
    return CFBridgingRelease(AXTextMarkerRangeCopyEndMarker((__bridge AXTextMarkerRangeRef)range));
}

static NSString *text_between(AXUIElementRef element, id from, id to) {
    id range = CFBridgingRelease(AXTextMarkerRangeCreate(
        kCFAllocatorDefault, (__bridge AXTextMarkerRef)from, (__bridge AXTextMarkerRef)to));
    id text = ax_value_for(element, kAXStringForTextMarkerRangeParameterizedAttribute, (__bridge CFTypeRef)range);
    return [text isKindOfClass:NSString.class] ? text : nil;
}

/// The paragraph of the caret, for a field that has text markers.
static NSDictionary *read_paragraph(AXUIElementRef element, NSRange selection) {
    id selected = marker_range(element, kAXSelectedTextMarkerRangeAttribute, nil);
    if (!selected) return nil;
    id start = marker_start(selected), end = marker_end(selected);
    if (!start || !end) return nil;
    BOOL collapsed = CFEqual((__bridge CFTypeRef)start, (__bridge CFTypeRef)end);
    CFStringRef paragraph = kAXParagraphTextMarkerRangeForTextMarkerParameterizedAttribute;
    id first = marker_range(element, paragraph, start);
    id last = collapsed ? first : marker_range(element, paragraph, end);
    id from = first ? marker_start(first) : marker(element, kAXStartTextMarkerAttribute);
    id to = last ? marker_end(last) : marker(element, kAXEndTextMarkerAttribute);
    if (!from || !to) return nil;

    NSString *before = text_between(element, from, start), *after = text_between(element, end, to);
    if (!before && !after) return nil;
    if (!before && CFEqual((__bridge CFTypeRef)from, (__bridge CFTypeRef)start)) before = @"";
    if (!after && CFEqual((__bridge CFTypeRef)end, (__bridge CFTypeRef)to)) after = @"";
    if (!before || !after) return nil;
    NSString *middle = collapsed ? @"" : text_between(element, start, end);
    if (!middle) {
        if (selection.location != NSNotFound && selection.length > 0) return nil;
        middle = @"";
    }
    if (before.length + middle.length + after.length > 4000) return nil;
    return field_joined(before, middle, after);
}

/// `{text, start, length}`, with a null text when the app gives none.
static NSDictionary *read_text(AXUIElementRef element, NSRange selection) {
    NSDictionary *paragraph = read_paragraph(element, selection);
    if (paragraph) return paragraph;
    NSUInteger count = MAX(0, ax_number(element, kAXNumberOfCharactersAttribute).integerValue);
    if (count > FieldWindowThreshold && selection.location != NSNotFound) {
        NSRange window = field_window(count, selection, FieldWindowRadius);
        CFRange range = CFRangeMake(window.location, window.length);
        id parameter = CFBridgingRelease(AXValueCreate(kAXValueTypeCFRange, &range));
        id text = ax_value_for(element, kAXStringForRangeParameterizedAttribute, (__bridge CFTypeRef)parameter);
        if ([text isKindOfClass:NSString.class]) {
            NSUInteger start = selection.location > window.location ? selection.location - window.location : 0;
            return field_cleaned(text, NSMakeRange(start, selection.length));
        }
    }
    NSString *value = ax_string(element, kAXValueAttribute);
    return value ? field_cleaned(value, selection) : nil;
}

static NSDictionary *field_value(
    NSRunningApplication *app, NSString *role, NSString *subrole, BOOL editable, BOOL secure, NSDictionary *text,
    NSRange selection
) {
    id range = NSNull.null;
    if (text) {
        range = @{@"start": text[@"start"], @"len": text[@"length"]};
    } else if (selection.location != NSNotFound) {
        range = @{@"start": @(selection.location), @"len": @(selection.length)};
    }
    return @{
        @"app": app_value(app) ?: NSNull.null, @"role": role, @"subrole": mac_value(subrole),
        @"editable": @(editable), @"secure": @(secure), @"text": text[@"text"] ?: NSNull.null, @"selection": range,
    };
}

static NSDictionary *read_field(void) {
    NSRange none = NSMakeRange(NSNotFound, 0);
    id focused = focused_element();
    if (!focused) {
        NSRunningApplication *app = NSWorkspace.sharedWorkspace.frontmostApplication;
        id<FieldClient> client = is_other(app) ? input_client(app.bundleIdentifier) : nil;
        NSDictionary *text = client ? field_snapshot(client) : nil;
        return text ? field_value(app, @"AXTextArea", nil, YES, NO, text, none) : nil;
    }
    id area = editable_area(focused);
    AXUIElementRef element = (__bridge AXUIElementRef)area;
    pid_t pid = 0;
    AXUIElementGetPid(element, &pid);
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    NSString *role = mac_valid(ax_string(element, kAXRoleAttribute) ?: @"unknown");
    NSString *subrole = ax_string(element, kAXSubroleAttribute);
    BOOL secure = [subrole isEqual:(__bridge id)kAXSecureTextFieldSubrole];
    BOOL editable = ax_is_settable(element, kAXValueAttribute);
    BOOL takes_text = editable || [@[@"AXTextField", @"AXTextArea", @"AXComboBox", @"AXSearchField"] containsObject:role];

    // The input method gives the text first, as in the Apple Accessibility
    // Keyboard. Accessibility is the second source.
    if (!secure && takes_text && ![subrole isEqual:@"AXDesktop"]) {
        id<FieldClient> client = input_client(app.bundleIdentifier);
        NSDictionary *text = client ? field_snapshot(client) : nil;
        if (text) return field_value(app, role, subrole, YES, NO, text, none);
    }
    NSRange selection = none;
    if (!ax_range(element, kAXSelectedTextRangeAttribute, &selection)) selection = none;
    NSDictionary *text = secure ? nil : read_text(element, selection);
    return field_value(app, role, subrole, editable, secure, text, selection);
}

// MARK: - The watcher

static bool watching;
static AXObserverRef observer;
static id observed;
static id last_element;
static NSDictionary *last_field;
static bool refresh_scheduled, refresh_again;

static void refresh(void) {
    if (!watching) return;
    NSDictionary *field = read_field();
    if (field == last_field || [field isEqual:last_field]) return;
    last_field = field;
    mac_emit(@"field", nil, YES);
}

void mac_focus_refresh_soon(void) {
    if (!watching) return;
    if (refresh_scheduled) {
        refresh_again = true;
        return;
    }
    refresh_scheduled = true;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        refresh_scheduled = false;
        refresh();
        if (!refresh_again) return;
        refresh_again = false;
        mac_focus_refresh_soon();
    });
}

/// Watches the focused element too, for the apps that announce a change only
/// there. The element before it goes first.
static void observe_focused(void) {
    CFStringRef names[2] = {kAXValueChangedNotification, kAXSelectedTextChangedNotification};
    for (int i = 0; observer && observed && i < 2; i++) {
        AXObserverRemoveNotification(observer, (__bridge AXUIElementRef)observed, names[i]);
    }
    observed = focused_element();
    for (int i = 0; observer && observed && i < 2; i++) {
        AXObserverAddNotification(observer, (__bridge AXUIElementRef)observed, names[i], NULL);
    }
}

static void changed(AXObserverRef from, AXUIElementRef element, CFStringRef name, void *context) {
    @autoreleasepool {
        if (from != observer) return;
        if (!CFEqual(name, kAXFocusedUIElementChangedNotification)) return refresh();
        observe_focused();
        // Some apps announce a new focus when only the text changed. Private
        // text stays hidden until the focus leaves its field, so only a
        // different element counts.
        id now = focused_element();
        BOOL same = now == last_element
            || (now && last_element && CFEqual((__bridge CFTypeRef)now, (__bridge CFTypeRef)last_element));
        last_element = now;
        if (!same) mac_emit(@"focus", nil, NO);
        refresh();
    }
}

static void stop_observing(void) {
    if (observer) {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), kCFRunLoopDefaultMode);
        CFRelease(observer);
    }
    observer = NULL;
    observed = nil;
}

static void follow(NSRunningApplication *app) {
    stop_observing();
    // The field belonged to the last app, so the next read counts even if it
    // looks the same.
    last_field = nil;
    last_element = nil;
    mac_emit(@"app", @{@"app": app_value(app) ?: NSNull.null}, NO);
    mac_emit(@"focus", nil, NO);
    if (!is_other(app)) return refresh();

    id root = app_element(app.processIdentifier);
    AXUIElementRef element = (__bridge AXUIElementRef)root;
    ax_enable_manual(element);
    if (AXObserverCreate(app.processIdentifier, changed, &observer) != kAXErrorSuccess) {
        observer = NULL;
        return refresh();
    }
    // Some apps announce a change on the app, and some on the field only.
    AXObserverAddNotification(observer, element, kAXFocusedUIElementChangedNotification, NULL);
    AXObserverAddNotification(observer, element, kAXValueChangedNotification, NULL);
    AXObserverAddNotification(observer, element, kAXSelectedTextChangedNotification, NULL);
    CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), kCFRunLoopDefaultMode);
    refresh();
    observe_focused();
    last_element = focused_element();
    // The focus often lands a moment after the app comes forward.
    mac_focus_refresh_soon();
}

void mac_focus_refollow(void) {
    @autoreleasepool {
        if (watching) follow(NSWorkspace.sharedWorkspace.frontmostApplication);
    }
}

void mac_focus_start(void) {
    @autoreleasepool {
        if (watching) return;
        watching = true;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            [NSWorkspace.sharedWorkspace.notificationCenter
                addObserverForName:NSWorkspaceDidActivateApplicationNotification
                            object:nil
                             queue:NSOperationQueue.mainQueue
                        usingBlock:^(NSNotification *note) {
                if (watching) follow(note.userInfo[NSWorkspaceApplicationKey]);
            }];
            // Not every app announces its edits, and none announces a caret
            // that the hardware keyboard moved.
            [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *timer) { refresh(); }];
            input_clients_changed(^{ refresh(); });
        });
        follow(NSWorkspace.sharedWorkspace.frontmostApplication);
    }
}

void mac_focus_stop(void) {
    watching = false;
    stop_observing();
    last_field = nil;
    last_element = nil;
}

/// The field of the last change, or a new read when nothing watches.
uint64_t mac_focus_field(void) {
    @autoreleasepool { return mac_give_json(watching ? last_field : read_field()); }
}

uint64_t mac_focus_app(void) {
    @autoreleasepool { return mac_give_json(app_value(NSWorkspace.sharedWorkspace.frontmostApplication)); }
}

// MARK: - Elements near the field

/// An element with the texts that were read, and room for its children.
static NSMutableDictionary *node_value(AXUIElementRef element, BOOL texts) {
    NSMutableDictionary *node = [NSMutableDictionary dictionary];
    node[@"role"] = mac_valid(ax_string(element, kAXRoleAttribute) ?: @"unknown");
    node[@"subrole"] = mac_value(ax_string(element, kAXSubroleAttribute));
    node[@"children"] = [NSMutableArray array];
    if (!texts) return node;
    node[@"title"] = mac_value(ax_string(element, kAXTitleAttribute));
    node[@"description"] = mac_value(ax_string(element, kAXDescriptionAttribute));
    node[@"value"] = mac_value(ax_string(element, kAXValueAttribute));
    node[@"placeholder"] = mac_value(ax_string(element, kAXPlaceholderValueAttribute));
    return node;
}

/// The nodes in reading order, each with its depth in place of its children.
static void flatten(NSMutableDictionary *node, NSUInteger depth, NSMutableArray *into) {
    NSArray *children = node[@"children"];
    [node removeObjectForKey:@"children"];
    node[@"depth"] = @(depth);
    if (!node[@"child_count"]) node[@"child_count"] = @(children.count);
    [into addObject:node];
    for (NSMutableDictionary *child in children) flatten(child, depth + 1, into);
}

/// One read near the field, off the main thread.
@interface ContextWalk : NSObject
@property NSArray<NSDictionary *> *matches;
@property NSDate *deadline;
@property NSUInteger visited;
@property NSUInteger characters;
@property BOOL done;
@end

@implementation ContextWalk

- (BOOL)step {
    self.visited++;
    if (self.visited > 2000 || self.deadline.timeIntervalSinceNow < 0) self.done = YES;
    return !self.done;
}

- (BOOL)wants:(NSDictionary *)node {
    for (NSDictionary *match in self.matches) {
        BOOL fits = YES;
        for (NSString *part in @[@"identifier", @"role", @"subrole"]) {
            if ([match[part] isKindOfClass:NSString.class] && ![match[part] isEqual:node[part]]) fits = NO;
        }
        if (fits) return YES;
    }
    return NO;
}

/// The elements from `element` on, in reading order. Only an element that a
/// rule names gets its texts.
- (NSMutableDictionary *)forward:(id)element {
    if (![self step]) return nil;
    AXUIElementRef ref = (__bridge AXUIElementRef)element;
    NSMutableDictionary *node = node_value(ref, NO);
    node[@"identifier"] = mac_value(ax_string(ref, kAXIdentifierAttribute));
    if ([self wants:node]) [node addEntriesFromDictionary:[self texts:ref]];
    for (id child in ax_children(ref)) {
        NSMutableDictionary *built = self.done ? nil : [self forward:child];
        if (built) [node[@"children"] addObject:built];
    }
    return node;
}

- (NSDictionary *)texts:(AXUIElementRef)element {
    NSMutableDictionary *texts = node_value(element, YES);
    [texts removeObjectsForKeys:@[@"role", @"subrole", @"children"]];
    return texts;
}

/// The static text of `element`, from its end to its start. It leaves out
/// the menus, the navigation, and the fields, which can hold drafts.
- (NSMutableDictionary *)backward:(id)element {
    if (![self step]) return nil;
    AXUIElementRef ref = (__bridge AXUIElementRef)element;
    NSMutableDictionary *node = node_value(ref, NO);
    NSArray *skipped = @[
        @"AXTextField", @"AXTextArea", @"AXComboBox", @"AXSearchField", @"AXMenuBar", @"AXMenu",
        @"AXLandmarkNavigation", @"AXSecureTextField",
    ];
    if ([skipped containsObject:node[@"role"]] || [skipped containsObject:node[@"subrole"]]) return node;
    for (id child in ax_children(ref).reverseObjectEnumerator) {
        NSMutableDictionary *built = self.done ? nil : [self backward:child];
        if (built) [node[@"children"] insertObject:built atIndex:0];
    }
    if (!self.done && [node[@"role"] isEqual:(__bridge id)kAXStaticTextRole]) {
        NSString *value = ax_string(ref, kAXValueAttribute);
        node[@"value"] = mac_value(value);
        // The rule in the app keeps 1500 characters, with 300 for a line.
        // Twice that is enough for it to find its own end.
        self.characters += MIN(value.length, 300u);
        if (self.characters > 3000) self.done = YES;
    }
    return node;
}

/// The elements above the field, each with what comes before the field.
- (NSMutableDictionary *)around:(NSArray *)path {
    NSMutableDictionary *below = nil;
    for (NSUInteger i = 0; i < path.count; i++) {
        AXUIElementRef ref = (__bridge AXUIElementRef)path[i];
        NSMutableDictionary *node = node_value(ref, i == 0 || i == path.count - 1);
        node[@"on_path"] = @YES;
        // The label of the field counts, not the text in it.
        node[@"value"] = NSNull.null;
        if (below) {
            [node[@"children"] addObject:below];
            NSArray *children = self.done ? @[] : ax_children(ref);
            NSUInteger position = [children indexOfObject:path[i - 1]];
            for (NSUInteger k = position == NSNotFound ? 0 : position; k > 0 && !self.done; k--) {
                NSMutableDictionary *built = [self backward:children[k - 1]];
                if (built) [node[@"children"] insertObject:built atIndex:0];
            }
        }
        below = node;
    }
    return below;
}
@end

/// The finished reads, until the app takes them. Main thread only.
static NSMutableDictionary<NSNumber *, NSArray *> *contexts;

/// Reads near the focused field of the app `pid`. With `matches`, it reads
/// the window from its start, for a rule of the app. With none, it reads what
/// comes before the field. It never reads a password field.
uint64_t mac_focus_context(int32_t pid, const uint8_t *matches, uint64_t length) {
    @autoreleasepool {
        uint64_t number = mac_next_id();
        NSData *json = [mac_text(matches, length) dataUsingEncoding:NSUTF8StringEncoding];
        NSArray *rules = [NSJSONSerialization JSONObjectWithData:json options:0 error:nil];
        NSURL *bundle = [NSRunningApplication runningApplicationWithProcessIdentifier:pid].bundleURL;
        BOOL electron = [NSFileManager.defaultManager fileExistsAtPath:
            [bundle.path stringByAppendingPathComponent:@"Contents/Frameworks/Electron Framework.framework"] ?: @""];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            @autoreleasepool {
                NSMutableArray *nodes = [NSMutableArray array];
                id app = app_element(pid);
                // A slow app must not hold the read for the default 6 seconds.
                AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)app, 0.25);
                if (electron) ax_enable_manual((__bridge AXUIElementRef)app);
                id focused = ax_element((__bridge AXUIElementRef)app, kAXFocusedUIElementAttribute);
                if (focused && !ax_is_secure((__bridge AXUIElementRef)focused)) {
                    NSMutableArray *path = [NSMutableArray array];
                    for (id element in ax_path((__bridge AXUIElementRef)focused)) {
                        [path addObject:element];
                        if ([ax_string((__bridge AXUIElementRef)element, kAXRoleAttribute) isEqual:(__bridge id)kAXWindowRole]) break;
                    }
                    ContextWalk *walk = [ContextWalk new];
                    walk.matches = [rules isKindOfClass:NSArray.class] ? rules : @[];
                    walk.deadline = [NSDate dateWithTimeIntervalSinceNow:0.3];
                    if (walk.matches.count > 0) {
                        // The field first, for its label, then the window.
                        NSMutableDictionary *field = node_value((__bridge AXUIElementRef)path[0], YES);
                        field[@"on_path"] = @YES;
                        field[@"value"] = NSNull.null;
                        flatten(field, 0, nodes);
                        NSMutableDictionary *window = [walk forward:path.lastObject];
                        if (window) flatten(window, 0, nodes);
                    } else {
                        flatten([walk around:path], 0, nodes);
                    }
                }
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (!contexts) contexts = [NSMutableDictionary dictionary];
                    contexts[@(number)] = nodes;
                    mac_emit(@"context", @{@"id": @(number)}, NO);
                });
            }
        });
        return number;
    }
}

uint64_t mac_focus_context_take(uint64_t number) {
    @autoreleasepool {
        NSArray *nodes = contexts[@(number)];
        [contexts removeObjectForKey:@(number)];
        return mac_give_json(nodes);
    }
}

/// The path from the app to the focused element is open. Every other element
/// costs its own attributes and a count, because a web page holds thousands.
static NSMutableDictionary *tree_node(id element, id focused, NSArray *path, BOOL opens) {
    AXUIElementRef ref = (__bridge AXUIElementRef)element;
    NSMutableDictionary *node = node_value(ref, YES);
    BOOL is_focused = focused && CFEqual((__bridge CFTypeRef)focused, ref);
    node[@"focused"] = @(is_focused);
    node[@"on_path"] = @(opens);
    CFIndex count = 0;
    if (opens && !is_focused) {
        NSArray *children = ax_children(ref);
        count = children.count;
        [children enumerateObjectsUsingBlock:^(id child, NSUInteger index, BOOL *stop) {
            BOOL on_path = [path containsObject:child];
            if (index < 40 || on_path) [node[@"children"] addObject:tree_node(child, focused, path, on_path)];
        }];
    } else {
        AXUIElementGetAttributeValueCount(ref, kAXChildrenAttribute, &count);
    }
    node[@"child_count"] = @(count);
    return node;
}

uint64_t mac_focus_tree(void) {
    @autoreleasepool {
        NSRunningApplication *app = NSWorkspace.sharedWorkspace.frontmostApplication;
        NSMutableArray *nodes = [NSMutableArray array];
        if (is_other(app)) {
            id root = app_element(app.processIdentifier);
            id focused = ax_element((__bridge AXUIElementRef)root, kAXFocusedUIElementAttribute);
            flatten(tree_node(root, focused, ax_path((__bridge AXUIElementRef)focused), YES), 0, nodes);
        }
        return mac_give_json(nodes);
    }
}
