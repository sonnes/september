// Generic passwords. The Swift reference is KeychainStore.
#import "bridge.h"
#import <Security/Security.h>

static NSMutableDictionary *query(
    const uint8_t *service, uint64_t service_length, const uint8_t *account, uint64_t account_length
) {
    return [@{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: mac_text(service, service_length),
        (__bridge id)kSecAttrAccount: mac_text(account, account_length),
    } mutableCopy];
}

/// Gives the status. `length` is `MAC_NONE` when there is no item.
int32_t mac_keychain_read(
    const uint8_t *service, uint64_t service_length, const uint8_t *account, uint64_t account_length, uint64_t *length
) {
    @autoreleasepool {
        *length = MAC_NONE;
        NSMutableDictionary *item = query(service, service_length, account, account_length);
        item[(__bridge id)kSecReturnData] = @YES;
        item[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitOne;
        CFTypeRef data = NULL;
        OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)item, &data);
        if (status == errSecItemNotFound) return errSecSuccess;
        if (status == errSecSuccess) *length = mac_give_data(CFBridgingRelease(data));
        return status;
    }
}

/// True when the item exists. It does not read the secret, so macOS does not
/// ask for permission.
bool mac_keychain_contains(
    const uint8_t *service, uint64_t service_length, const uint8_t *account, uint64_t account_length
) {
    @autoreleasepool {
        NSMutableDictionary *item = query(service, service_length, account, account_length);
        item[(__bridge id)kSecReturnAttributes] = @YES;
        item[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitOne;
        CFTypeRef found = NULL;
        OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)item, &found);
        if (found) CFRelease(found);
        return status == errSecSuccess;
    }
}

int32_t mac_keychain_write(
    const uint8_t *service, uint64_t service_length, const uint8_t *account, uint64_t account_length,
    const uint8_t *secret, uint64_t secret_length
) {
    @autoreleasepool {
        NSMutableDictionary *item = query(service, service_length, account, account_length);
        NSData *data = [NSData dataWithBytes:secret length:secret_length];
        NSDictionary *change = @{(__bridge id)kSecValueData: data};
        OSStatus status = SecItemUpdate((__bridge CFDictionaryRef)item, (__bridge CFDictionaryRef)change);
        if (status != errSecItemNotFound) return status;
        item[(__bridge id)kSecValueData] = data;
        return SecItemAdd((__bridge CFDictionaryRef)item, NULL);
    }
}

int32_t mac_keychain_delete(
    const uint8_t *service, uint64_t service_length, const uint8_t *account, uint64_t account_length
) {
    @autoreleasepool {
        NSDictionary *item = query(service, service_length, account, account_length);
        OSStatus status = SecItemDelete((__bridge CFDictionaryRef)item);
        return status == errSecItemNotFound ? errSecSuccess : status;
    }
}

uint64_t mac_keychain_message(int32_t status) {
    @autoreleasepool {
        NSString *message = CFBridgingRelease(SecCopyErrorMessageString(status, NULL));
        return mac_give_text(message ?: [NSString stringWithFormat:@"Keychain error %d", status]);
    }
}
