#pragma once
#import <Foundation/Foundation.h>
#import "SSProvider.h"
#import <sys/stat.h>
#import <fcntl.h>
#import <unistd.h>
#import <errno.h>
#import <notify.h>

#define SSSBRequestNotification "com.user.smartscreen.ai.sb.request"
static inline NSString *SSSBMailboxPath(void) {
    NSString *provider=SSProviderPath();
    if (!provider.length) return nil;
    return [provider.stringByDeletingLastPathComponent stringByAppendingPathComponent:@".smartscreen-ai-springboard"];
}
static inline BOOL SSSBValidID(NSString *identifier) {
    if (![identifier isKindOfClass:NSString.class] || identifier.length!=36) return NO;
    NSCharacterSet *allowed=[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef-"];
    return [identifier rangeOfCharacterFromSet:allowed.invertedSet].location==NSNotFound;
}
static inline int SSSBDirectoryFD(void) {
    static int pinned=-1;
    if(pinned>=0)return pinned;
    NSString *path=SSSBMailboxPath();if(!path)return -1;
    if(mkdir(path.fileSystemRepresentation,0700)!=0&&errno!=EEXIST)return -1;
    int fd=open(path.fileSystemRepresentation,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC);if(fd<0)return -1;
    struct stat st;
    if(fstat(fd,&st)!=0||!S_ISDIR(st.st_mode)||st.st_uid!=getuid()||(st.st_mode&077)!=0){close(fd);return -1;}
    pinned=fd;return pinned;
}
static inline NSString *SSSBFileName(NSString *identifier,NSString *suffix) {
    if(!SSSBValidID(identifier)||![@[@"req",@"res",@"cancel"] containsObject:suffix]||SSSBDirectoryFD()<0)return nil;
    return [identifier stringByAppendingFormat:@".%@",suffix];
}
static inline BOOL SSSBWrite(NSString *identifier, NSString *suffix, NSDictionary *object) {
    NSString *name=SSSBFileName(identifier,suffix);if(!name||![object isKindOfClass:NSDictionary.class])return NO;
    NSData *data=[NSPropertyListSerialization dataWithPropertyList:object format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    if(!data||!data.length||data.length>3500000)return NO;
    int fd=openat(SSSBDirectoryFD(),name.fileSystemRepresentation,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC,0600);if(fd<0)return NO;
    const uint8_t *bytes=data.bytes;size_t left=data.length;BOOL ok=YES;
    while(left){ssize_t n=write(fd,bytes,left);if(n<0&&errno==EINTR)continue;if(n<=0){ok=NO;break;}bytes+=n;left-=(size_t)n;}
    if(ok)ok=fsync(fd)==0;close(fd);if(!ok)unlinkat(SSSBDirectoryFD(),name.fileSystemRepresentation,0);return ok;
}
static inline NSDictionary *SSSBRead(NSString *identifier, NSString *suffix) {
    NSString *name=SSSBFileName(identifier,suffix);if(!name)return nil;
    int fd=openat(SSSBDirectoryFD(),name.fileSystemRepresentation,O_RDONLY|O_NOFOLLOW|O_CLOEXEC);if(fd<0)return nil;
    struct stat st;if(fstat(fd,&st)!=0||!S_ISREG(st.st_mode)||st.st_uid!=getuid()||(st.st_mode&077)!=0||st.st_size<8||st.st_size>3500000){close(fd);return nil;}
    NSMutableData *data=[NSMutableData dataWithLength:(NSUInteger)st.st_size];uint8_t *bytes=data.mutableBytes;size_t left=data.length;BOOL ok=YES;
    while(left){ssize_t n=read(fd,bytes,left);if(n<0&&errno==EINTR)continue;if(n<=0){ok=NO;break;}bytes+=n;left-=(size_t)n;}close(fd);
    if(!ok)return nil;id value=[NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL];return [value isKindOfClass:NSDictionary.class]?value:nil;
}
static inline void SSSBDelete(NSString *identifier, NSString *suffix) {
    NSString *name=SSSBFileName(identifier,suffix);if(name)unlinkat(SSSBDirectoryFD(),name.fileSystemRepresentation,0);
}
