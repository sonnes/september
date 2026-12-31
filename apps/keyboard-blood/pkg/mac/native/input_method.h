#pragma once
#import "field.h"

/// The input client of the app with this bundle ID, or nil when the input
/// method is not active in it.
id<FieldClient> input_client(NSString *bundle_id);
/// Runs `block` each time that a client starts or ends.
void input_clients_changed(void (^block)(void));
