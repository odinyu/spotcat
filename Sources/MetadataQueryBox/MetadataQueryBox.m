#import "include/MetadataQueryBox.h"

/// NSMetadataQuery 设条件或 start 时会抛 NSException。Swift 接不住，进程会直接退出。
BOOL SpotcatStartMetadataQuery(id queryObject, id predicateObject, id scopesObject) {
    NSMetadataQuery *query = queryObject;
    @try {
        if (scopesObject) query.searchScopes = scopesObject;
        query.predicate = predicateObject;
        return [query startQuery];
    } @catch (NSException *exception) {
        NSLog(@"Spotcat: metadata query failed: %@", exception.reason);
        @try {
            [query stopQuery];
        } @catch (NSException *ignored) {
        }
        return NO;
    }
}
