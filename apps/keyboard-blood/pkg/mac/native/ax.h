// Typed reads of the accessibility attributes of another app. Each read gives
// nil when the app does not answer.
#pragma once
#import <ApplicationServices/ApplicationServices.h>
#import <Foundation/Foundation.h>

id ax_value(AXUIElementRef element, CFStringRef attribute);
NSString *ax_string(AXUIElementRef element, CFStringRef attribute);
NSNumber *ax_number(AXUIElementRef element, CFStringRef attribute);
id ax_element(AXUIElementRef element, CFStringRef attribute);
NSArray *ax_children(AXUIElementRef element);
/// An attribute with a parameter.
id ax_value_for(AXUIElementRef element, CFStringRef attribute, CFTypeRef parameter);
bool ax_range(AXUIElementRef element, CFStringRef attribute, NSRange *range);
bool ax_is_settable(AXUIElementRef element, CFStringRef attribute);
bool ax_is_secure(AXUIElementRef element);
/// The focused element and its parents, up to the app.
NSArray *ax_path(AXUIElementRef focused);
/// Asks a Chrome or Electron app for its full tree. These apps build no tree
/// until an assistive app asks for one.
void ax_enable_manual(AXUIElementRef app);
/// Walks the menu bar of an app from the top, parents first.
/// False when the app has no menu bar.
bool ax_walk_menu_bar(pid_t pid, void (^visit)(AXUIElementRef element, NSUInteger depth, BOOL *stop));
