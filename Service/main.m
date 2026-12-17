#import "Vault.h"
#import "../Shared/SSProvider.h"
#import <xpc/xpc.h>
#import <mach/message.h>
#import <dlfcn.h>
#import <unistd.h>
#import <pwd.h>
#import <os/log.h>
#import <errno.h>
#import <string.h>

static os_log_t SSServiceLog(void) {
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ log = os_log_create(APELIN_PACKAGE_ID, "xpc-service"); });
    return log;
}

extern void xpc_dictionary_get_audit_token(xpc_object_t, audit_token_t *);
extern int csops_audittoken(pid_t, unsigned, void *, size_t, audit_token_t *);
extern CFTypeRef SecTaskCreateWithAuditToken(CFAllocatorRef, audit_token_t);
extern CFStringRef SecTaskCopySigningIdentifier(CFTypeRef, CFErrorRef *);
extern NSURLSessionDataTask *SSServiceTranslate(NSString *,NSString *,NSDictionary *,void (^)(NSDictionary *));

// XNU codesign.h / cs_blobs.h constants; these SPI headers are not in iPhoneOS SDK.
enum { SSCSStatus = 0, SSCSValidationCategory = 17, SSPlatformCategory = 1,
       SSCSValid = 1, SSCSAdhoc = 2, SSCSPlatformBinary = 0x04000000 };
static BOOL SSIsPreferences(audit_token_t token) {
    pid_t pid = (pid_t)token.val[5];
    uint32_t flags = 0, category = 0;
    if (csops_audittoken(pid, SSCSValidationCategory, &category, sizeof(category), &token) || category != SSPlatformCategory ||
        csops_audittoken(pid, SSCSStatus, &flags, sizeof(flags), &token) ||
        (flags & (SSCSValid | SSCSAdhoc | SSCSPlatformBinary)) != (SSCSValid | SSCSPlatformBinary)) return NO;
    CFTypeRef task = SecTaskCreateWithAuditToken(NULL,token);
    if (!task) return NO;
    NSString *identifier = CFBridgingRelease(SecTaskCopySigningIdentifier(task,NULL));
    CFRelease(task);
    return [identifier isEqualToString:@"com.apple.Preferences"];
}

static BOOL SSIsFrontmost(audit_token_t token) {
    static CFStringRef (*copyFront)(void);
    static void (*getPID)(CFStringRef, pid_t *);
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *handle = dlopen("/System/Library/PrivateFrameworks/SpringBoardServices.framework/SpringBoardServices", RTLD_LOCAL | RTLD_LAZY);
        if (handle) {
            copyFront = dlsym(handle,"SBSCopyFrontmostApplicationDisplayIdentifier");
            getPID = dlsym(handle,"SBSProcessIDForDisplayIdentifier");
        }
    });
    if (!copyFront || !getPID) return NO;
    NSString *front = CFBridgingRelease(copyFront());
    pid_t pid = -1;
    if (!front.length) return NO;
    getPID((__bridge CFStringRef)front,&pid);
    if (pid <= 0 || (uint32_t)pid != token.val[5] || ![front isEqual:CFBridgingRelease(copyFront())]) return NO;
    uint32_t flags = 0;
    // Bind SpringBoard's current PID to the kernel message sender's pidversion.
    return csops_audittoken(pid,SSCSStatus,&flags,sizeof(flags),&token) == 0 && (flags & SSCSValid);
}

static dispatch_queue_t queue;
static NSUInteger peers, jobs;
static BOOL SSRateAllowed(void) {
    static NSTimeInterval start;
    static unsigned count;
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (now-start >= 60) { start = now; count = 0; }
    if (count >= 120) return NO;
    count++;
    return YES;
}

static void SSReply(xpc_connection_t peer, xpc_object_t reply, NSDictionary *body) {
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:body format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    if (!data) return;
    xpc_dictionary_set_data(reply,"body",data.bytes,data.length);
    xpc_connection_send_message(peer,reply);
}

static NSDictionary *SSDecode(xpc_object_t event) {
    size_t size = 0;
    const void *bytes = xpc_dictionary_get_data(event,"body",&size);
    if (!bytes || size < 8 || size > 3600000 || memcmp(bytes,"bplist00",8)) return nil;
    NSData *data = [NSData dataWithBytes:bytes length:size];
    id body = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL];
    return [body isKindOfClass:NSDictionary.class] ? body : nil;
}

static void SSAccept(xpc_connection_t peer) {
    if (peers >= 32 || xpc_connection_get_euid(peer) != geteuid()) { xpc_connection_cancel(peer); return; }
    peers++;
    __block BOOL closed = NO, busy = NO;
    __block NSURLSessionDataTask *task = nil;    __block NSUInteger generation = 0, requests = 0;
    xpc_connection_set_target_queue(peer,queue);
    dispatch_source_t lifetime = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,0,queue);
    dispatch_source_set_timer(lifetime,dispatch_time(DISPATCH_TIME_NOW,70*NSEC_PER_SEC),DISPATCH_TIME_FOREVER,0);
    dispatch_source_set_event_handler(lifetime, ^{ xpc_connection_cancel(peer); });
    dispatch_resume(lifetime);
    xpc_connection_set_event_handler(peer, ^(xpc_object_t event) { @autoreleasepool {
        if (xpc_get_type(event) == XPC_TYPE_ERROR) {
            os_log_error(SSServiceLog(), "SmartScreen %{public}s xpc peer error category=%{public}s", APELIN_BUILD_ID, event == XPC_ERROR_CONNECTION_INVALID ? "invalid" : event == XPC_ERROR_CONNECTION_INTERRUPTED ? "interrupted" : "other");
            if (!closed) {
                closed = YES; peers--; dispatch_source_cancel(lifetime);
                if (busy) { busy = NO; jobs--; [task cancel]; task = nil; }
                xpc_connection_cancel(peer);
            }
            return;
        }
        if (closed || xpc_get_type(event) != XPC_TYPE_DICTIONARY) return;
        xpc_object_t reply = xpc_dictionary_create_reply(event);
        if (!reply) { xpc_connection_cancel(peer); return; }
        __block void (^respond)(NSDictionary *) = ^(NSDictionary *body){ SSReply(peer,reply,body); };
        if (++requests > 16 || !SSRateAllowed()) { respond(SSError(@"请求过于频繁")); xpc_connection_cancel(peer); return; }
        audit_token_t token = {0};
        xpc_dictionary_get_audit_token(event,&token);
        if (token.val[1] != geteuid() || token.val[3] != getuid() || (pid_t)token.val[5] <= 0) {
            os_log_error(SSServiceLog(), "SmartScreen %{public}s xpc rejected category=identity", APELIN_BUILD_ID);
            respond(SSError(@"调用者身份无效"));
            return;
        }
        NSDictionary *body = SSDecode(event);
        id op = body[@"op"];
        if (!body) os_log_error(SSServiceLog(), "SmartScreen %{public}s xpc rejected category=decode", APELIN_BUILD_ID);        respond = ^(NSDictionary *response) { SSReply(peer,reply,response); };
        if ([op isEqual:@"ping"]) { respond(@{@"pong":@YES}); return; }
        BOOL status = [op isEqual:@"status"], save = [op isEqual:@"save"], translate = [op isEqual:@"translate"];
        if (!status && !save && !translate) { respond(SSError(@"无效的请求")); return; }
        if (save && !SSIsPreferences(token)) { respond(SSError(@"仅允许系统设置保存配置")); return; }
        NSDictionary *config = SSReadConfig();
        if (!config) { respond(SSError(@"无法读取钥匙串配置")); return; }
        if (status) { respond(SSStatus(config)); return; }
        if (save) { respond(SSSave(body,config)); return; }
        NSString *engine = body[@"engine"], *text = body[@"text"];
        id selected = SSSharedProvider();
        if (![engine isKindOfClass:NSString.class] || ![engine isEqual:selected] || ![SSFields()[engine] count] || !SSStringFits(text,5000) || !text.length) { respond(SSError(@"默认引擎已更改或翻译文本无效")); return; }
        if (busy || jobs >= 4) { respond(SSError(@"翻译服务繁忙")); return; }
        NSMutableDictionary *credentials = [@{@"TranslateEngine":engine} mutableCopy];
        for (NSString *key in SSFields()[engine]) {
            if (![config[key] length]) { respond(SSError(@"翻译凭据不完整")); return; }
            credentials[key] = config[key];
        }
        if (!SSIsFrontmost(token)) { respond(SSError(@"无法确认请求来自前台应用")); return; }
        busy = YES; jobs++;
        NSUInteger job = ++generation;
        void (^finish)(NSDictionary *) = ^(NSDictionary *outcome) {
            dispatch_async(queue, ^{
                if (closed || !busy || generation != job) return;
                busy = NO; jobs--; task = nil;
                NSString *result = outcome[@"result"];
                if (!outcome[@"error"] && SSStringFits(result,131072) && result.length) respond(@{@"result":result});
                else respond(SSError(@"翻译失败，请检查网络、凭据和额度"));
            });
        };
        task = SSServiceTranslate(engine,text,[credentials copy],finish);
        if (!task) finish(nil);
    }});
    xpc_connection_activate(peer);
}

int main(void) { @autoreleasepool {
    struct passwd *mobile = getpwnam("mobile");
    if (!mobile || !mobile->pw_uid || geteuid() != mobile->pw_uid || getuid() != mobile->pw_uid) {
        int error = errno;
        os_log_error(SSServiceLog(), "SmartScreen %{public}s service startup failed category=identity errno=%d description=%{public}s", APELIN_BUILD_ID, error, strerror(error));
        return 1;
    }
    queue = dispatch_queue_create("com.user.smartscreen.translate.service",DISPATCH_QUEUE_SERIAL);
    static xpc_connection_t listener;
    typedef xpc_connection_t (*CreateService)(const char *, dispatch_queue_t, uint64_t);
    void *xpc = dlopen("/usr/lib/system/libxpc.dylib", RTLD_LAZY | RTLD_LOCAL);
    CreateService createService = xpc ? (CreateService)dlsym(xpc,"xpc_connection_create_mach_service") : NULL;
    if (!createService) {
        int error = errno;
        os_log_error(SSServiceLog(), "SmartScreen %{public}s service startup failed category=xpc-symbol errno=%d description=%{public}s", APELIN_BUILD_ID, error, strerror(error));
        return 1;
    }
    listener = createService("com.user.smartscreen.translate",queue,XPC_CONNECTION_MACH_SERVICE_LISTENER);
    if (!listener) {
        int error = errno;
        os_log_error(SSServiceLog(), "SmartScreen %{public}s service startup failed category=listener-create errno=%d description=%{public}s", APELIN_BUILD_ID, error, strerror(error));
        return 1;
    }
    os_log(SSServiceLog(), "SmartScreen %{public}s service listener active service=com.user.smartscreen.translate", APELIN_BUILD_ID);
    xpc_connection_set_event_handler(listener, ^(xpc_connection_t peer){
        if (xpc_get_type(peer) == XPC_TYPE_CONNECTION) SSAccept(peer);
    });
    xpc_connection_activate(listener);
    dispatch_main();
}}
