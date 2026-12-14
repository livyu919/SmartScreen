#pragma once
#import <Foundation/Foundation.h>
#import <xpc/xpc.h>
#import <dlfcn.h>

// One connection per operation: cancelling a sheet also disconnects its job.
static inline dispatch_block_t SSCallBroker(NSDictionary *body, void (^callback)(NSDictionary *)) {
    NSData *encoded = [NSPropertyListSerialization dataWithPropertyList:body format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    dispatch_queue_t queue = dispatch_queue_create("com.user.smartscreen.broker-client", DISPATCH_QUEUE_SERIAL);
    typedef xpc_connection_t (*CreateConnection)(const char *, dispatch_queue_t, uint64_t);
    CreateConnection create = (CreateConnection)dlsym(RTLD_DEFAULT, "xpc_connection_create_mach_service");
    uint64_t flags = XPC_CONNECTION_MACH_SERVICE_PRIVILEGED;
#if APELIN_BOOTSTRAP_ROOTHIDE
    // The daemon lives in user/501. Keep the working privileged path in Settings,
    // the only client that submits credentials.
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.Preferences"] && ![body[@"op"] isEqual:@"save"]) flags = 0;
#endif
    xpc_connection_t connection = create ? create("com.user.smartscreen.translate", queue, flags) : nil;
    if (!encoded || !connection) {
        dispatch_async(dispatch_get_main_queue(), ^{ callback(@{@"error":@"无法连接本机翻译服务"}); });
        return ^{};
    }
    __block BOOL done = NO;
    void (^finish)(NSDictionary *) = ^(NSDictionary *reply) {
        if (done) return;
        done = YES;
        xpc_connection_cancel(connection);
        if (reply) dispatch_async(dispatch_get_main_queue(), ^{ callback(reply); });
    };
    xpc_connection_set_event_handler(connection, ^(xpc_object_t event) {
        if (xpc_get_type(event) == XPC_TYPE_ERROR) finish(@{@"error":@"当前进程无法连接本机翻译服务，请检查服务是否已启动。"});
    });
    xpc_connection_resume(connection);
    xpc_object_t message = xpc_dictionary_create(NULL, NULL, 0);
    xpc_dictionary_set_data(message, "body", encoded.bytes, encoded.length);
    xpc_connection_send_message_with_reply(connection, message, queue, ^(xpc_object_t response) {
        size_t length = 0;
        const void *bytes = xpc_get_type(response) == XPC_TYPE_DICTIONARY ? xpc_dictionary_get_data(response,"body",&length) : NULL;
        id result = bytes && length <= 262144 ? [NSPropertyListSerialization propertyListWithData:[NSData dataWithBytes:bytes length:length] options:0 format:NULL error:NULL] : nil;
        finish([result isKindOfClass:NSDictionary.class] ? result : @{@"error":@"本机翻译服务不可用或回复无效。"});
    });
    int64_t timeout = [body[@"op"] isEqual:@"status"] ? 2 : 22;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, timeout * NSEC_PER_SEC),queue,^{ finish(@{@"error":@"本机翻译服务响应超时。"}); });
    return ^{ dispatch_async(queue, ^{ finish(nil); }); };
}
