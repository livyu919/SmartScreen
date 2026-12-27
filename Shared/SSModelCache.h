#import <Foundation/Foundation.h>
#import <CommonCrypto/CommonDigest.h>

static NSData *SSModelIdentity(NSString *base, NSString *key) {
    NSData *input=[[NSString stringWithFormat:@"%@\n%@",base,key] dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(input.bytes,(CC_LONG)input.length,digest);
    return [NSData dataWithBytes:digest length:sizeof(digest)];
}
static NSCache *SSModelCache(void) {
    static NSCache *cache;
    static dispatch_once_t once;
    dispatch_once(&once,^{cache=[NSCache new]; cache.countLimit=32;});
    return cache;
}
static NSArray *SSCachedModels(NSData *identity) {
    NSDictionary *entry=[SSModelCache() objectForKey:identity];
    return [entry[@"expires"] doubleValue]>NSDate.date.timeIntervalSince1970 ? entry[@"models"] : nil;
}
static void SSCacheModels(NSData *identity, NSArray *models) {
    if ([models isKindOfClass:NSArray.class] && models.count)
        [SSModelCache() setObject:@{@"models":models,@"expires":@(NSDate.date.timeIntervalSince1970+300)} forKey:identity];
}
