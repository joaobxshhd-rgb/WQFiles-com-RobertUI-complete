#import <Foundation/Foundation.h>
#include <stdint.h>
#include <stdbool.h>

// Shims: when Robert exploit objects are not linked, these keep Swift happy.
// Real access goes through wq_grant / wq_hotdog_*.

int64_t worse_query(NSString *path, NSString *group, bool alt_flags, bool create_dir) {
    (void)group; (void)alt_flags; (void)create_dir;
    if (path == nil) return -1;
    // Prefer WQ unified grant.
    extern BOOL wq_grant(NSString *path);
    return wq_grant(path) ? 1 : -1;
}

void worse_query_release(int64_t handle) {
    (void)handle;
}

// Optional MCM symbol stub — returns nil so Swift falls through to WQ path.
NSString * _Nullable MCMActivateContainerPath(int mode, NSString *bundleID, bool create, NSString * _Nullable * _Nullable errorOut) {
    (void)mode; (void)bundleID; (void)create;
    if (errorOut) *errorOut = @"MCM bridge not linked; using WQ LaunchServices";
    return nil;
}
