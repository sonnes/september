// The Swift reference is AXElement.
#import "ax.h"

id ax_value(AXUIElementRef element, CFStringRef attribute) {
    CFTypeRef value = NULL;
    if (AXUIElementCopyAttributeValue(element, attribute, &value) != kAXErrorSuccess) return nil;
    return CFBridgingRelease(value);
}

id ax_value_for(AXUIElementRef element, CFStringRef attribute, CFTypeRef parameter) {
    CFTypeRef value = NULL;
    if (AXUIElementCopyParameterizedAttributeValue(element, attribute, parameter, &value) != kAXErrorSuccess) return nil;
    return CFBridgingRelease(value);
}

NSString *ax_string(AXUIElementRef element, CFStringRef attribute) {
    id value = ax_value(element, attribute);
    return [value isKindOfClass:NSString.class] ? value : nil;
}

NSNumber *ax_number(AXUIElementRef element, CFStringRef attribute) {
    id value = ax_value(element, attribute);
    return [value isKindOfClass:NSNumber.class] ? value : nil;
}

id ax_element(AXUIElementRef element, CFStringRef attribute) {
    id value = ax_value(element, attribute);
    return value && CFGetTypeID((__bridge CFTypeRef)value) == AXUIElementGetTypeID() ? value : nil;
}

NSArray *ax_children(AXUIElementRef element) {
    id value = ax_value(element, kAXChildrenAttribute);
    return [value isKindOfClass:NSArray.class] ? value : @[];
}

bool ax_range(AXUIElementRef element, CFStringRef attribute, NSRange *range) {
    id value = ax_value(element, attribute);
    if (!value || CFGetTypeID((__bridge CFTypeRef)value) != AXValueGetTypeID()) return false;
    CFRange found;
    if (!AXValueGetValue((__bridge AXValueRef)value, kAXValueTypeCFRange, &found)) return false;
    *range = NSMakeRange(found.location, found.length);
    return true;
}

bool ax_is_settable(AXUIElementRef element, CFStringRef attribute) {
    Boolean settable = false;
    AXUIElementIsAttributeSettable(element, attribute, &settable);
    return settable;
}

bool ax_is_secure(AXUIElementRef element) {
    return [ax_string(element, kAXSubroleAttribute) isEqual:(__bridge id)kAXSecureTextFieldSubrole];
}

NSArray *ax_path(AXUIElementRef focused) {
    NSMutableArray *path = [NSMutableArray array];
    id current = (__bridge id)focused;
    // A misbehaving app can report a cycle of parents.
    while (current && path.count < 64) {
        [path addObject:current];
        current = ax_element((__bridge AXUIElementRef)current, kAXParentAttribute);
    }
    return path;
}

void ax_enable_manual(AXUIElementRef app) {
    AXUIElementSetAttributeValue(app, CFSTR("AXManualAccessibility"), kCFBooleanTrue);
}

static void walk(
    AXUIElementRef element, NSUInteger depth, NSUInteger *count, BOOL *stop,
    void (^visit)(AXUIElementRef, NSUInteger, BOOL *)
) {
    if (*stop || *count >= 2000) return;
    *count += 1;
    visit(element, depth, stop);
    if (depth >= 6) return;
    for (id child in ax_children(element)) {
        if (*stop) return;
        walk((__bridge AXUIElementRef)child, depth + 1, count, stop, visit);
    }
}

bool ax_walk_menu_bar(pid_t pid, void (^visit)(AXUIElementRef, NSUInteger, BOOL *)) {
    id app = CFBridgingRelease(AXUIElementCreateApplication(pid));
    id bar = ax_element((__bridge AXUIElementRef)app, kAXMenuBarAttribute);
    if (!bar) return false;
    NSUInteger count = 0;
    BOOL stop = NO;
    walk((__bridge AXUIElementRef)bar, 0, &count, &stop, visit);
    return true;
}
