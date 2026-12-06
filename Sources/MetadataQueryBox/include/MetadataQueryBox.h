#import <Foundation/Foundation.h>

/// 在 ObjC 里接住 NSMetadataQuery 的异常。失败返回 NO，不会让进程退出。
BOOL SpotcatStartMetadataQuery(id query, id predicate, id scopes);
