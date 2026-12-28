//
//  WQ3105.m
//  WQ Files
//
//  3105 package engine: apply, restore originals, reset and delete, plus the
//  Installed Packages screen. Containers are resolved through LaunchServices
//  (or the container metadata files) and every read and write goes through
//  WQAccess, so replaced files are also backed up in WQ Files' Backups.
//
//  GPL-3.0-or-later.
//

#import "WQ3105.h"
#import "WQAccess.h"
#import "WQLaunchServices.h"
#import "WQDir.h"
#import "WQLocalization.h"
#import <Security/Security.h>
#import <sys/stat.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

// Declared in WQDir.h.
@class WQDirViewController;

static NSString *const kWQ3105Manifest = @"3105-manifest.plist";
static NSString *const kWQ3105State = @"3105-state.plist";
static NSString *const kWQ3105PackageFile = @"package.3105";
static NSString *const kWQ3105Files = @"Files";
static NSString *const kWQ3105Originals = @"Originals";
static NSString *const kWQ3105KeyService = @"cz.kolbi.wqfiles.3105";
static NSString *const kWQAppDataRoot = @"/private/var/mobile/Containers/Data/Application";

#pragma mark - Paths and validation

NSString *wq_3105_root(void)
{
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    NSString *root = [docs stringByAppendingPathComponent:@"3105"];
    [[NSFileManager defaultManager] createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:nil];
    return root;
}

static NSString *wq_3105_err(NSString **out, NSString *message)
{
    if (out) *out = message;
    return message;
}

// "com.example.app": at least two dot-separated parts of letters, digits and
// hyphens (not first or last), no slash, not a container UUID.
static BOOL wq_3105_valid_bundle(NSString *value)
{
    if (!value.length || value.length > 255 || [[NSUUID alloc] initWithUUIDString:value]) return NO;
    if ([value containsString:@"/"] || [value containsString:@"\\"]) return NO;
    NSArray *parts = [value componentsSeparatedByString:@"."];
    if (parts.count < 2) return NO;
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:
        @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-"];
    for (NSString *part in parts) {
        if (!part.length || [part hasPrefix:@"-"] || [part hasSuffix:@"-"]) return NO;
        if ([part rangeOfCharacterFromSet:allowed.invertedSet].location != NSNotFound) return NO;
    }
    return YES;
}

// A relative path inside a container: no leading slash, no "\\", no empty,
// "." or ".." components, no control characters, at most 4096 bytes.
static BOOL wq_3105_valid_relative(NSString *value)
{
    if (!value.length || value.length > 4096 || [value hasPrefix:@"/"]) return NO;
    if ([value containsString:@"\\"] || [value containsString:@"//"]) return NO;
    if ([value rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound) return NO;
    for (NSString *part in [value componentsSeparatedByString:@"/"])
        if (!part.length || [part isEqualToString:@"."] || [part isEqualToString:@".."]) return NO;
    return YES;
}

static NSString *wq_3105_canonical(NSString *path)
{
    NSString *p = path.stringByStandardizingPath;
    if ([p isEqualToString:@"/var"] || [p hasPrefix:@"/var/"]) p = [@"/private" stringByAppendingString:p];
    return p;
}

static BOOL wq_3105_is_app_container(NSString *path)
{
    NSString *p = wq_3105_canonical(path);
    if (![p.stringByDeletingLastPathComponent isEqualToString:kWQAppDataRoot]) return NO;
    return [[NSUUID alloc] initWithUUIDString:p.lastPathComponent] != nil;
}

static BOOL wq_3105_is_dir(NSString *path)
{
    struct stat st;
    return wq_stat(path, &st) && S_ISDIR(st.st_mode);
}

static BOOL wq_3105_exists(NSString *path)
{
    struct stat st;
    return wq_stat(path, &st);
}

#pragma mark - Containers

static NSDictionary<NSString *, NSString *> *wq_3105_container_map(void)
{
    NSMutableDictionary *map = [NSMutableDictionary new];
    for (NSString *path in wq_ls_container_paths(nil)) {
        NSString *bundle = wq_bundle_id_for_container(path);
        if (bundle.length && wq_3105_is_app_container(path) && !map[bundle]) map[bundle] = wq_3105_canonical(path);
    }
    if (map.count) return map;
    // No LaunchServices database: read the container metadata files.
    NSString *root = kWQAppDataRoot;
    for (NSString *name in wq_list(root, NULL) ?: @[]) {
        NSString *container = [root stringByAppendingPathComponent:name];
        if (!wq_3105_is_app_container(container)) continue;
        NSData *data = wq_read([container stringByAppendingPathComponent:@".com.apple.mobile_container_manager.metadata.plist"], 1024 * 1024, NULL);
        NSDictionary *meta = data ? [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:nil] : nil;
        NSString *bundle = [meta[@"MCMMetadataIdentifier"] isKindOfClass:NSString.class] ? meta[@"MCMMetadataIdentifier"] : nil;
        if (bundle.length && !map[bundle]) map[bundle] = wq_3105_canonical(container);
    }
    return map;
}

// The target inside the app's data container, or nil when a path component
// is a symbolic link (patch targets never pass through links).
static NSString *wq_3105_target(NSString *container, NSString *relative, NSString **error)
{
    NSString *path = container;
    NSArray *parts = [relative componentsSeparatedByString:@"/"];
    for (NSUInteger i = 0; i < parts.count; i++) {
        path = [path stringByAppendingPathComponent:parts[i]];
        struct stat st;
        if (!wq_stat(path, &st)) break;   // missing from here on: created below
        if (S_ISLNK(st.st_mode)) { wq_3105_err(error, WQLocalized(@"Patch targets cannot pass through symbolic links.")); return nil; }
        if (i + 1 < parts.count && !S_ISDIR(st.st_mode)) {
            wq_3105_err(error, WQLocalizedFormat(@"%@ is not a folder.", path)); return nil;
        }
    }
    return path;
}

static BOOL wq_3105_make_parents(NSString *container, NSString *target, NSString **error)
{
    NSString *parent = target.stringByDeletingLastPathComponent;
    if (wq_3105_is_dir(parent)) return YES;
    NSString *rel = [parent substringFromIndex:MIN(parent.length, container.length + 1)];
    NSString *path = container;
    for (NSString *part in [rel componentsSeparatedByString:@"/"]) {
        path = [path stringByAppendingPathComponent:part];
        if (wq_3105_is_dir(path)) continue;
        if (!wq_create_dir(path, error)) return NO;
    }
    return YES;
}

#pragma mark - Content key (Keychain)

static NSMutableDictionary *wq_3105_query(NSString *account)
{
    return [@{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kWQ3105KeyService,
        (__bridge id)kSecAttrAccount: account ?: @"",
    } mutableCopy];
}

static void wq_3105_key_save(NSString *account, NSString *key)
{
    if (!account.length || !key.length) return;
    SecItemDelete((__bridge CFDictionaryRef)wq_3105_query(account));
    NSMutableDictionary *item = wq_3105_query(account);
    item[(__bridge id)kSecValueData] = [key dataUsingEncoding:NSUTF8StringEncoding];
    item[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
    OSStatus status = SecItemAdd((__bridge CFDictionaryRef)item, NULL);
    if (status != errSecSuccess) wq_log(@"3105: keychain save failed (%d)", (int)status);
}

static NSString *wq_3105_key_load(NSString *account)
{
    if (!account.length) return nil;
    NSMutableDictionary *query = wq_3105_query(account);
    query[(__bridge id)kSecReturnData] = @YES;
    query[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitOne;
    CFTypeRef result = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)query, &result) != errSecSuccess || !result) return nil;
    NSData *data = (__bridge_transfer NSData *)result;
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

static void wq_3105_key_delete(NSString *account)
{
    if (account.length) SecItemDelete((__bridge CFDictionaryRef)wq_3105_query(account));
}

#pragma mark - Packages

static NSDictionary *wq_3105_read_plist(NSString *path)
{
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data) return nil;
    id plist = [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:nil];
    return [plist isKindOfClass:NSDictionary.class] ? plist : nil;
}

static BOOL wq_3105_write_plist(NSDictionary *plist, NSString *path)
{
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:plist format:NSPropertyListXMLFormat_v1_0 options:0 error:nil];
    return data && [data writeToFile:path atomically:YES];
}

static unsigned long long wq_3105_folder_size(NSString *dir)
{
    unsigned long long total = 0;
    for (NSString *name in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:nil]) {
        NSString *path = [dir stringByAppendingPathComponent:name];
        struct stat st;
        if (lstat(path.fileSystemRepresentation, &st) != 0) continue;
        if (S_ISREG(st.st_mode)) total += (unsigned long long)st.st_size;
        else if (S_ISDIR(st.st_mode)) total += wq_3105_folder_size(path);
    }
    return total;
}

NSArray<NSDictionary *> *wq_3105_packages(NSString **errorText)
{
    NSFileManager *fm = NSFileManager.defaultManager;
    NSError *error = nil;
    NSMutableArray *packages = [NSMutableArray new];
    for (NSString *group in [fm contentsOfDirectoryAtPath:wq_3105_root() error:&error] ?: @[]) {
        NSString *groupPath = [wq_3105_root() stringByAppendingPathComponent:group];
        for (NSString *uuid in [fm contentsOfDirectoryAtPath:groupPath error:nil] ?: @[]) {
            NSString *path = [groupPath stringByAppendingPathComponent:uuid];
            NSDictionary *info = wq_3105_package(path);
            if (info) [packages addObject:info];
        }
    }
    if (!packages.count && error) wq_3105_err(errorText, error.localizedDescription);
    return [packages sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [b[@"modified"] compare:a[@"modified"]];
    }];
}

NSDictionary *wq_3105_package(NSString *workspacePath)
{
    NSDictionary *manifest = wq_3105_read_plist([workspacePath stringByAppendingPathComponent:kWQ3105Manifest]);
    if (!manifest) return nil;
    NSDictionary *state = wq_3105_read_plist([workspacePath stringByAppendingPathComponent:kWQ3105State]) ?: @{};
    NSDate *modified = [[NSFileManager defaultManager] attributesOfItemAtPath:workspacePath error:nil][NSFileModificationDate] ?: NSDate.distantPast;
    NSMutableDictionary *info = [@{
        @"path": workspacePath,
        @"name": manifest[@"name"] ?: workspacePath.lastPathComponent,
        @"category": [manifest[@"category"] isKindOfClass:NSString.class] && [manifest[@"category"] length] ? manifest[@"category"] : @"Avatar",
        @"author": manifest[@"author"] ?: @"",
        @"packageID": manifest[@"packageID"] ?: workspacePath.lastPathComponent,
        @"protected": @([manifest[@"passwordProtected"] boolValue]),
        @"isPrivate": @([manifest[@"isPrivate"] boolValue]),
        @"ruleCount": @([(manifest[@"rules"] ?: @[]) count]),
        @"bundles": manifest[@"bundleIdentifiers"] ?: @[],
        @"rules": manifest[@"rules"] ?: @[],
        @"applied": @([state[@"applied"] boolValue]),
        @"appliedAt": state[@"appliedAt"] ?: NSDate.distantPast,
        @"modified": modified,
        @"size": @(wq_3105_folder_size(workspacePath)),
        @"packageFile": [workspacePath stringByAppendingPathComponent:kWQ3105PackageFile],
        @"keyStored": @(wq_3105_key_load(manifest[@"packageID"]).length > 0),
    } mutableCopy];
    return info;
}

// The package's files, decoded with the remembered key (or the password).
static BOOL wq_3105_export_files(NSString *workspacePath, NSString **error)
{
    NSDictionary *manifest = wq_3105_read_plist([workspacePath stringByAppendingPathComponent:kWQ3105Manifest]);
    NSString *packageID = manifest[@"packageID"];
    NSString *packageFile = [workspacePath stringByAppendingPathComponent:kWQ3105PackageFile];
    if (!packageID || ![NSFileManager.defaultManager fileExistsAtPath:packageFile]) {
        wq_3105_err(error, WQLocalized(@"This is not a valid .3105 patch package.")); return NO;
    }
    NSString *files = [workspacePath stringByAppendingPathComponent:kWQ3105Files];
    [[NSFileManager defaultManager] removeItemAtPath:files error:nil];
    [[NSFileManager defaultManager] createDirectoryAtPath:files withIntermediateDirectories:YES attributes:nil error:nil];
    NSDictionary *result = [WQ3105Package exportFile:packageFile toDirectory:files password:nil
                                          contentKey:wq_3105_key_load(packageID)];
    if (![result[@"ok"] boolValue]) {
        wq_3105_err(error, result[@"error"] ?: WQLocalized(@"The patch files could not be decoded. Unlock the package first."));
        return NO;
    }
    wq_3105_key_save(packageID, result[@"contentKey"]);
    return YES;
}

#pragma mark - Apply, restore, reset

// One write of a package file into a container, with its original recorded.
typedef struct {
    NSString *target;
    NSString *source;
    NSString *original;   // copy of the original, or nil when the file was new
} WQ3105Step;

static BOOL wq_3105_write_step(WQ3105Step step, NSString **error)
{
    if (wq_3105_exists(step.target)) return wq_write_from_file(step.target, step.source, error);
    return wq_create_file_from(step.target, step.source, error);
}

static BOOL wq_3105_undo_step(WQ3105Step step, BOOL hadOriginal, NSString **error)
{
    if (!hadOriginal) {
        if (wq_3105_exists(step.target)) wq_delete(step.target, error);
        return YES;
    }
    if (wq_3105_exists(step.target)) return wq_write_from_file(step.target, step.original, error);
    return wq_create_file_from(step.target, step.original, error);
}

BOOL wq_3105_apply(NSString *workspacePath, NSString **errorText)
{
    NSDictionary *info = wq_3105_package(workspacePath);
    if (!info) { wq_3105_err(errorText, WQLocalized(@"This is not a valid .3105 patch package.")); return NO; }
    if ([info[@"applied"] boolValue]) {
        wq_3105_err(errorText, WQLocalized(@"This patch is already active. Reset it or restore the originals before applying it again."));
        return NO;
    }
    if (![info[@"keyStored"] boolValue]) {
        wq_3105_err(errorText, WQLocalized(@"Unlock this package with its password first."));
        return NO;
    }
    NSString *error = nil;
    if (!wq_3105_export_files(workspacePath, &error)) { wq_3105_err(errorText, error); return NO; }
    NSDictionary *map = wq_3105_container_map();
    NSMutableArray *targets = [NSMutableArray new];
    NSMutableArray *steps = [NSMutableArray new];
    NSMutableSet *seen = [NSMutableSet new];

    for (NSDictionary *rule in info[@"rules"]) {
        NSString *bundle = rule[@"bundleID"];
        NSString *relative = rule[@"relativePath"];
        if (![bundle isKindOfClass:NSString.class] || ![relative isKindOfClass:NSString.class] ||
            !wq_3105_valid_bundle(bundle) || !wq_3105_valid_relative(relative)) {
            wq_3105_err(errorText, WQLocalized(@"The target must be a safe path relative to the app data container.")); return NO;
        }
        NSString *container = map[bundle];
        if (!container) {
            wq_3105_err(errorText, WQLocalizedFormat(@"The app bundle %@ is not installed or cannot be opened. No patch files were changed.", bundle));
            return NO;
        }
        NSString *target = wq_3105_target(container, relative, &error);
        if (!target) { wq_3105_err(errorText, error); return NO; }
        if ([seen containsObject:target]) {
            wq_3105_err(errorText, WQLocalized(@"Two rules point to the same app file.")); return NO;
        }
        [seen addObject:target];
        NSString *source = [[workspacePath stringByAppendingPathComponent:kWQ3105Files]
                            stringByAppendingPathComponent:bundle];
        source = [source stringByAppendingPathComponent:relative];
        if (!wq_3105_exists(source)) {
            wq_3105_err(errorText, WQLocalizedFormat(@"Replacement file missing for %@.", relative)); return NO;
        }
        [targets addObject:[@{ @"bundleID": bundle, @"relativePath": relative, @"target": target } mutableCopy]];
        [steps addObject:(@[target, source])];
    }

    NSString *originals = [workspacePath stringByAppendingPathComponent:kWQ3105Originals];
    [[NSFileManager defaultManager] createDirectoryAtPath:originals withIntermediateDirectories:YES attributes:nil error:nil];
    NSMutableArray *done = [NSMutableArray new];
    for (NSUInteger i = 0; i < steps.count; i++) {
        NSString *target = steps[i][0], *source = steps[i][1];
        NSMutableDictionary *t = targets[i];
        NSString *original = nil;
        if (wq_3105_exists(target)) {
            struct stat st;
            if (!wq_stat(target, &st) || !S_ISREG(st.st_mode)) {
                error = WQLocalizedFormat(@"%@ is not a regular file.", target.lastPathComponent); break;
            }
            original = [[originals stringByAppendingPathComponent:t[@"bundleID"]]
                        stringByAppendingPathComponent:t[@"relativePath"]];
            [[NSFileManager defaultManager] createDirectoryAtPath:original.stringByDeletingLastPathComponent
                                      withIntermediateDirectories:YES attributes:nil error:nil];
            NSString *readError = nil;
            NSData *data = wq_read(target, 0, &readError);
            if (!data || ![data writeToFile:original atomically:YES]) {
                error = readError ?: WQLocalizedFormat(@"The original of %@ could not be saved.", target.lastPathComponent);
                original = nil; break;
            }
            if (!wq_3105_make_parents(map[t[@"bundleID"]], target, &error)) break;
        } else {
            if (!wq_3105_make_parents(map[t[@"bundleID"]], target, &error)) break;
        }
        WQ3105Step step = { target, source, original };
        if (!wq_3105_write_step(step, &error)) break;
        t[@"original"] = original ? original : @"";
        [done addObject:t];
    }
    if (!error && done.count == targets.count) {
        NSDictionary *state = @{ @"applied": @YES, @"appliedAt": [NSDate date], @"targets": done };
        if (!wq_3105_write_plist(state, [workspacePath stringByAppendingPathComponent:kWQ3105State])) {
            error = WQLocalized(@"The patch state could not be saved.");
        }
    }
    if (error) {
        for (NSDictionary *t in done.reverseObjectEnumerator) {
            NSString *original = [t[@"original"] length] ? t[@"original"] : nil;
            wq_3105_undo_step((WQ3105Step){ t[@"target"], nil, original }, original != nil, NULL);
        }
        wq_log(@"3105: apply %@: %@", info[@"name"], error);
        wq_3105_err(errorText, error);
        return NO;
    }
    wq_log(@"3105: applied %@ (%lu files)", info[@"name"], (unsigned long)done.count);
    return YES;
}

static NSArray<NSDictionary *> *wq_3105_state_targets(NSString *workspacePath)
{
    return wq_3105_read_plist([workspacePath stringByAppendingPathComponent:kWQ3105State])[@"targets"] ?: @[];
}

BOOL wq_3105_restore(NSString *workspacePath, NSString **errorText)
{
    NSDictionary *info = wq_3105_package(workspacePath);
    if (!info) { wq_3105_err(errorText, WQLocalized(@"This is not a valid .3105 patch package.")); return NO; }
    NSArray *targets = wq_3105_state_targets(workspacePath);
    if (!targets.count && ![info[@"applied"] boolValue]) {
        wq_3105_err(errorText, WQLocalized(@"This patch is not applied. Nothing to restore.")); return NO;
    }
    NSString *error = nil;
    for (NSDictionary *t in targets) {
        NSString *original = [t[@"original"] length] ? t[@"original"] : nil;
        if (!wq_3105_undo_step((WQ3105Step){ t[@"target"], nil, original }, original != nil, &error)) break;
    }
    if (error) {
        wq_log(@"3105: restore %@: %@", info[@"name"], error);
        wq_3105_err(errorText, error);
        return NO;
    }
    [[NSFileManager defaultManager] removeItemAtPath:[workspacePath stringByAppendingPathComponent:kWQ3105State] error:nil];
    wq_log(@"3105: restored originals of %@ (%lu files)", info[@"name"], (unsigned long)targets.count);
    return YES;
}

BOOL wq_3105_reset(NSString *workspacePath, NSString **errorText)
{
    NSDictionary *info = wq_3105_package(workspacePath);
    if (!info) { wq_3105_err(errorText, WQLocalized(@"This is not a valid .3105 patch package.")); return NO; }
    NSString *error = nil;
    if (!wq_3105_export_files(workspacePath, &error)) { wq_3105_err(errorText, error); return NO; }
    NSArray *targets = wq_3105_state_targets(workspacePath);
    for (NSDictionary *t in targets) {
        NSString *source = [[workspacePath stringByAppendingPathComponent:kWQ3105Files]
                            stringByAppendingPathComponent:t[@"bundleID"]];
        source = [source stringByAppendingPathComponent:t[@"relativePath"]];
        WQ3105Step step = { t[@"target"], source, nil };
        if (!wq_3105_write_step(step, &error)) {
            wq_3105_err(errorText, error);
            return NO;
        }
    }
    wq_log(@"3105: reset %@ (%lu files)", info[@"name"], (unsigned long)targets.count);
    return YES;
}

BOOL wq_3105_delete(NSString *workspacePath, NSString **error)
{
    NSDictionary *info = wq_3105_package(workspacePath);
    if (!info) { wq_3105_err(error, WQLocalized(@"This is not a valid .3105 patch package.")); return NO; }
    if ([info[@"applied"] boolValue]) {
        wq_3105_err(error, WQLocalized(@"This patch is still active. Restore its original files before deleting the package."));
        return NO;
    }
    NSString *group = workspacePath.stringByDeletingLastPathComponent;
    [[NSFileManager defaultManager] removeItemAtPath:workspacePath error:nil];
    if ([[NSFileManager defaultManager] contentsOfDirectoryAtPath:group error:nil].count == 0)
        [[NSFileManager defaultManager] removeItemAtPath:group error:nil];
    wq_3105_key_delete(info[@"packageID"]);
    return YES;
}

#pragma mark - Import

static NSString *wq_3105_format_size(unsigned long long bytes)
{
    if (bytes < 1024) return [NSString stringWithFormat:@"%llu B", bytes];
    if (bytes < 1024 * 1024) return [NSString stringWithFormat:@"%.1f KB", bytes / 1024.0];
    return [NSString stringWithFormat:@"%.1f MB", bytes / (1024.0 * 1024.0)];
}

#pragma mark - UI helpers

static UIAlertController *wq_3105_alert(NSString *title, NSString *message, NSString *cancel)
{
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    if (cancel) [alert addAction:[UIAlertAction actionWithTitle:cancel style:UIAlertActionStyleCancel handler:nil]];
    return alert;
}

typedef void (^WQ3105Completion)(BOOL ok, NSString *message);

static void wq_3105_run(NSString *title, NSString *message, BOOL (^work)(NSString **error), WQ3105Completion done)
{
    UIWindow *window = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes)
        if ([scene isKindOfClass:UIWindowScene.class]) window = ((UIWindowScene *)scene).keyWindow;
    UIViewController *top = window.rootViewController;
    while (top.presentedViewController) top = top.presentedViewController;
    if (!top) { done(NO, WQLocalized(@"No window is open.")); return; }
    UIAlertController *waiting = wq_3105_alert(title, message, nil);
    [top presentViewController:waiting animated:YES completion:^{
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSString *error = nil;
            BOOL ok = work(&error);
            dispatch_async(dispatch_get_main_queue(), ^{
                [waiting dismissViewControllerAnimated:YES completion:^{ done(ok, error); }];
            });
        });
    }];
}

#pragma mark - Packages list

@interface WQ3105DetailViewController : UITableViewController
- (instancetype)initWithPackage:(NSDictionary *)package;
@end

@interface WQ3105PackagesViewController : UITableViewController <UIDocumentPickerDelegate>
- (instancetype)initWithCategory:(NSString *)category;
@end

@interface WQ3105FutureViewController : UIViewController
- (instancetype)initWithTitle:(NSString *)title subtitle:(NSString *)subtitle symbol:(NSString *)symbol;
@end

@implementation WQ3105PackagesViewController {
    NSArray<NSDictionary *> *_packages;
    NSString *_error;
    UIView *_drawerPanel;
    UIView *_drawerDim;
    CAGradientLayer *_neonBorder;
    BOOL _drawerOpen;
    NSString *_category;
}

- (instancetype)init
{
    return [self initWithCategory:@"Avatar"];
}

- (instancetype)initWithCategory:(NSString *)category
{
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) {
        _category = [category copy] ?: @"Avatar";
        self.title = [_category isEqualToString:@"Avatar"] ? WQLocalized(@"Avatar") : _category;
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.blackColor;
    self.tableView.backgroundColor = UIColor.blackColor;
    self.tableView.separatorColor = [UIColor colorWithWhite:1 alpha:0.10];
    self.tableView.tintColor = [UIColor colorWithRed:0.18 green:0.55 blue:1 alpha:1];
    self.navigationController.navigationBar.prefersLargeTitles = NO;
    self.navigationController.navigationBar.barStyle = UIBarStyleBlack;
    self.navigationController.navigationBar.tintColor = [UIColor colorWithRed:0.20 green:0.60 blue:1 alpha:1];
    self.navigationController.navigationBar.titleTextAttributes = @{ NSForegroundColorAttributeName: UIColor.whiteColor };
    self.refreshControl = [UIRefreshControl new];
    [self.refreshControl addTarget:self action:@selector(reload) forControlEvents:UIControlEventValueChanged];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"folder"]
                                                                                  style:UIBarButtonItemStylePlain
                                                                                 target:self action:@selector(showRoot)];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                                                                                           target:self action:@selector(importPackage)];
    [self installNeonBorder];
    [self installDrawerHandle];
}

- (void)installNeonBorder
{
    _neonBorder = [CAGradientLayer layer];
    _neonBorder.colors = @[
        (id)[UIColor colorWithRed:0.05 green:0.35 blue:1 alpha:1].CGColor,
        (id)[UIColor colorWithRed:0.65 green:0.10 blue:1 alpha:1].CGColor,
        (id)[UIColor colorWithRed:0.05 green:0.80 blue:1 alpha:1].CGColor,
        (id)[UIColor colorWithRed:0.05 green:0.35 blue:1 alpha:1].CGColor
    ];
    _neonBorder.startPoint = CGPointMake(0, 0.5);
    _neonBorder.endPoint = CGPointMake(1, 0.5);
    _neonBorder.frame = self.view.bounds;
    _neonBorder.cornerRadius = 18;
    _neonBorder.masksToBounds = YES;
    _neonBorder.borderWidth = 1.5;
    _neonBorder.borderColor = UIColor.whiteColor.CGColor;
    _neonBorder.opacity = 0.85;
    [self.view.layer addSublayer:_neonBorder];
    CABasicAnimation *move = [CABasicAnimation animationWithKeyPath:@"locations"];
    move.fromValue = @[@-0.2, @0.1, @0.4, @0.7];
    move.toValue = @[@0.3, @0.6, @0.9, @1.2];
    move.duration = 3.2;
    move.repeatCount = HUGE_VALF;
    [_neonBorder addAnimation:move forKey:@"wq-neon-flow"];
}

- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    _neonBorder.frame = self.view.bounds;
    _neonBorder.cornerRadius = 18;
}

- (void)installDrawerHandle
{
    UIButtonConfiguration *config = [UIButtonConfiguration tintedButtonConfiguration];
    config.image = [UIImage systemImageNamed:@"line.3.horizontal"];
    config.baseForegroundColor = [UIColor colorWithRed:0.35 green:0.75 blue:1 alpha:1];
    config.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    UIButton *handle = [UIButton buttonWithConfiguration:config primaryAction:[UIAction actionWithHandler:^(UIAction *__unused action) {
        [self toggleDrawer];
    }]];
    handle.translatesAutoresizingMaskIntoConstraints = NO;
    handle.accessibilityLabel = WQLocalized(@"Open 3105 menu");
    handle.layer.shadowColor = [UIColor systemBlueColor].CGColor;
    handle.layer.shadowOpacity = 0.7;
    handle.layer.shadowRadius = 12;
    [self.view addSubview:handle];
    [NSLayoutConstraint activateConstraints:@[
        [handle.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:4],
        [handle.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],
        [handle.widthAnchor constraintEqualToConstant:42],
        [handle.heightAnchor constraintEqualToConstant:52]
    ]];
}

- (void)toggleDrawer
{
    if (_drawerOpen) { [self closeDrawer]; return; }
    _drawerOpen = YES;
    _drawerDim = [[UIView alloc] initWithFrame:self.view.bounds];
    _drawerDim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.70];
    _drawerDim.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view insertSubview:_drawerDim atIndex:0];
    [_drawerDim addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(closeDrawer)]];
    _drawerPanel = [UIView new];
    _drawerPanel.backgroundColor = [UIColor colorWithRed:0.015 green:0.02 blue:0.045 alpha:0.98];
    _drawerPanel.layer.cornerRadius = 22;
    _drawerPanel.layer.cornerCurve = kCACornerCurveContinuous;
    _drawerPanel.layer.borderWidth = 1;
    _drawerPanel.layer.borderColor = [UIColor colorWithRed:0.15 green:0.55 blue:1 alpha:0.65].CGColor;
    _drawerPanel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_drawerPanel];
    NSArray<NSString *> *items = @[ @"Cache", @"Avatar", @"Skin", @"External", @"Holograma", @"Tutoriais", @"Bypass Hora", @"Configurações" ];
    UIStackView *stack = [[UIStackView alloc] initWithFrame:CGRectZero];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 7;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    UILabel *heading = [UILabel new];
    heading.text = @"3105 PATCHES";
    heading.textColor = UIColor.whiteColor;
    heading.font = [UIFont systemFontOfSize:17 weight:UIFontWeightBold];
    heading.translatesAutoresizingMaskIntoConstraints = NO;
    [stack addArrangedSubview:heading];
    for (NSUInteger i = 0; i < items.count; i++) {
        UIButtonConfiguration *buttonConfig = [UIButtonConfiguration plainButtonConfiguration];
        buttonConfig.title = items[i];
        buttonConfig.image = [UIImage systemImageNamed:@[@"archivebox", @"person.crop.circle", @"paintbrush", @"network", @"sparkles", @"book", @"clock", @"gearshape"][i]];
        buttonConfig.imagePadding = 12;
        buttonConfig.contentInsets = NSDirectionalEdgeInsetsMake(12, 14, 12, 14);
        BOOL selected = [items[i] isEqualToString:self->_category];
        buttonConfig.baseForegroundColor = selected ? UIColor.whiteColor : UIColor.secondaryLabelColor;
        buttonConfig.background.backgroundColor = selected ? [UIColor colorWithRed:0.05 green:0.32 blue:0.75 alpha:0.75] : UIColor.clearColor;
        buttonConfig.background.cornerRadius = 12;
        UIButton *button = [UIButton buttonWithConfiguration:buttonConfig primaryAction:[UIAction actionWithHandler:^(UIAction *__unused action) {
            [self drawerSelectItem:items[i]];
        }]];
        [stack addArrangedSubview:button];
    }
    UILabel *hint = [UILabel new];
    hint.text = @"PUXE A BARRA PARA FECHAR";
    hint.textColor = [UIColor colorWithWhite:1 alpha:0.35];
    hint.font = [UIFont systemFontOfSize:9 weight:UIFontWeightSemibold];
    hint.textAlignment = NSTextAlignmentCenter;
    hint.translatesAutoresizingMaskIntoConstraints = NO;
    [stack addArrangedSubview:hint];
    [_drawerPanel addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [_drawerDim.topAnchor constraintEqualToAnchor:self.view.topAnchor], [_drawerDim.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [_drawerDim.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor], [_drawerDim.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_drawerPanel.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:8], [_drawerPanel.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor constant:-8],
        [_drawerPanel.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:8], [_drawerPanel.widthAnchor constraintEqualToConstant:278],
        [stack.topAnchor constraintEqualToAnchor:_drawerPanel.topAnchor constant:28], [stack.leadingAnchor constraintEqualToAnchor:_drawerPanel.leadingAnchor constant:14],
        [stack.trailingAnchor constraintEqualToAnchor:_drawerPanel.trailingAnchor constant:-14], [stack.bottomAnchor constraintLessThanOrEqualToAnchor:_drawerPanel.bottomAnchor constant:-20]
    ]];
    _drawerPanel.transform = CGAffineTransformMakeTranslation(-300, 0);
    [UIView animateWithDuration:0.28 delay:0 usingSpringWithDamping:0.88 initialSpringVelocity:0.2 options:UIViewAnimationOptionCurveEaseOut animations:^{
        self->_drawerPanel.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)drawerSelectItem:(NSString *)item
{
    [self closeDrawer];
    if ([item isEqualToString:@"Configurações"]) {
        [self.navigationController pushViewController:[[WQ3105FutureViewController alloc] initWithTitle:item subtitle:WQLocalized(@"Configurações da central de patches 3105") symbol:@"gearshape.fill"] animated:YES];
        return;
    }
    if ([item isEqualToString:@"Bypass Hora"]) {
        [self.navigationController pushViewController:[[WQ3105FutureViewController alloc] initWithTitle:item subtitle:WQLocalized(@"Área preparada para a próxima função") symbol:@"clock.badge.checkmark"] animated:YES];
        return;
    }
    [self.navigationController pushViewController:[[WQ3105PackagesViewController alloc] initWithCategory:item] animated:YES];
}

- (void)closeDrawer
{
    if (!_drawerOpen) return;
    _drawerOpen = NO;
    [UIView animateWithDuration:0.20 animations:^{ self->_drawerPanel.transform = CGAffineTransformMakeTranslation(-300, 0); self->_drawerDim.alpha = 0; } completion:^(__unused BOOL finished) {
        [self->_drawerPanel removeFromSuperview];
        [self->_drawerDim removeFromSuperview];
        self->_drawerPanel = nil;
        self->_drawerDim = nil;
    }];
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [self reload];
}

- (void)reload
{
    NSString *error = nil;
    NSArray *all = wq_3105_packages(&error);
    NSPredicate *predicate = [NSPredicate predicateWithBlock:^BOOL(NSDictionary *pkg, NSDictionary *_) {
        return [pkg[@"category"] isEqualToString:self->_category];
    }];
    self->_packages = [all filteredArrayUsingPredicate:predicate];
    self->_error = error;
    [self.tableView reloadData];
    [self.refreshControl endRefreshing];
}

- (void)showRoot
{
    WQDirViewController *dir = [[WQDirViewController alloc] initWithPath:wq_3105_root() title:WQLocalized(@"3105")];
    if (dir) [self.navigationController pushViewController:dir animated:YES];
}

- (void)importPackage
{
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc]
        initForOpeningContentTypes:@[[UTType typeWithIdentifier:@"cz.kolbi.wqfiles.3105"]] asCopy:YES];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)__unused controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls
{
    NSURL *url = urls.firstObject;
    if (url) wq_3105_present_import(self, url);
}

- (NSInteger)tableView:(UITableView *)__unused tableView numberOfRowsInSection:(NSInteger)__unused section
{
    return MAX(1, (NSInteger)_packages.count);
}

- (NSString *)tableView:(UITableView *)__unused tableView titleForFooterInSection:(NSInteger)__unused section
{
    if (_packages.count) return WQLocalized(@"Open a .3105 package from Files or the share sheet to install it. Applying writes the package's files into the target app's data container; the originals are kept in WQ Files' Backups and can be restored at any time. Close the target app before applying or restoring.");
    return _error ?: WQLocalized(@"No patches installed. Open a .3105 package from Files or the share sheet to install it.");
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"pkg"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"pkg"];
    UIListContentConfiguration *c = [UIListContentConfiguration subtitleCellConfiguration];
    if (!_packages.count) {
        c.text = WQLocalized(@"No Patches Installed");
        c.secondaryText = WQLocalized(@"Use the + button to import a .3105 file.");
        c.textProperties.color = UIColor.secondaryLabelColor;
        cell.contentConfiguration = c;
        cell.accessoryType = UITableViewCellAccessoryNone;
        cell.accessoryView = nil;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }
    NSDictionary *pkg = _packages[indexPath.row];
    c.text = pkg[@"name"];
    NSMutableArray *meta = [NSMutableArray new];
    if ([pkg[@"author"] length]) [meta addObject:[NSString stringWithFormat:WQLocalized(@"by %@"), pkg[@"author"]]];
    [meta addObject:[NSString stringWithFormat:WQLocalized(@"%lu files"), (unsigned long)[pkg[@"ruleCount"] unsignedIntegerValue]]];
    [meta addObject:[pkg[@"applied"] boolValue] ? WQLocalized(@"Active") : WQLocalized(@"Not applied")];
    c.secondaryText = [meta componentsJoinedByString:@" · "];
    c.image = [UIImage systemImageNamed:[pkg[@"applied"] boolValue] ? @"checkmark.seal.fill" : @"doc.badge.gearshape"];
    c.imageProperties.tintColor = [pkg[@"applied"] boolValue] ? UIColor.systemGreenColor : UIColor.systemGrayColor;
    cell.contentConfiguration = c;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    UILabel *status = [UILabel new];
    status.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    status.text = [pkg[@"protected"] boolValue] ? WQLocalized(@"Locked") : ([pkg[@"applied"] boolValue] ? WQLocalized(@"Active") : @"");
    status.textColor = [pkg[@"protected"] boolValue] ? UIColor.systemOrangeColor : UIColor.systemGreenColor;
    [status sizeToFit];
    cell.accessoryView = status.text.length ? status : nil;
    cell.accessoryType = status.text.length ? UITableViewCellAccessoryNone : UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (!_packages.count) return;
    [self.navigationController pushViewController:[[WQ3105DetailViewController alloc] initWithPackage:_packages[indexPath.row]] animated:YES];
}

- (UIContextMenuConfiguration *)tableView:(UITableView *)__unused tableView contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath point:(CGPoint)__unused point
{
    if (!_packages.count) return nil;
    NSDictionary *pkg = _packages[indexPath.row];
    return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(__unused NSArray<UIAction *> *suggested) {
        NSMutableArray *actions = [NSMutableArray new];
        [actions addObject:[UIAction actionWithTitle:WQLocalized(@"Share .3105") image:[UIImage systemImageNamed:@"square.and.arrow.up"] identifier:nil handler:^(UIAction *__unused a) {
            UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:pkg[@"packageFile"]]] applicationActivities:nil];
            share.popoverPresentationController.sourceView = self.view;
            [self presentViewController:share animated:YES completion:nil];
        }]];
        [actions addObject:[UIAction actionWithTitle:WQLocalized(@"Delete Package") image:[UIImage systemImageNamed:@"trash"] identifier:nil handler:^(UIAction *__unused a) {
            NSString *error = nil;
            if (!wq_3105_delete(pkg[@"path"], &error)) [self presentViewController:wq_3105_alert(WQLocalized(@"Can't Delete"), error, WQLocalized(@"OK")) animated:YES completion:nil];
            else [self reload];
        }]];
        return [UIMenu menuWithChildren:actions];
    }];
}

@end

#pragma mark - Package detail

@implementation WQ3105FutureViewController {
    NSString *_screenTitle;
    NSString *_screenSubtitle;
    NSString *_symbol;
}

- (instancetype)initWithTitle:(NSString *)title subtitle:(NSString *)subtitle symbol:(NSString *)symbol
{
    if ((self = [super init])) {
        _screenTitle = [title copy];
        _screenSubtitle = [subtitle copy];
        _symbol = [symbol copy];
        self.title = title;
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.blackColor;
    UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:_symbol]];
    icon.tintColor = [UIColor colorWithRed:0.15 green:0.65 blue:1 alpha:1];
    icon.translatesAutoresizingMaskIntoConstraints = NO;
    UILabel *title = [UILabel new];
    title.text = _screenTitle;
    title.textColor = UIColor.whiteColor;
    title.font = [UIFont systemFontOfSize:28 weight:UIFontWeightBold];
    title.textAlignment = NSTextAlignmentCenter;
    title.translatesAutoresizingMaskIntoConstraints = NO;
    UILabel *subtitle = [UILabel new];
    subtitle.text = _screenSubtitle;
    subtitle.textColor = [UIColor colorWithWhite:1 alpha:0.55];
    subtitle.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    subtitle.textAlignment = NSTextAlignmentCenter;
    subtitle.numberOfLines = 0;
    subtitle.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:icon]; [self.view addSubview:title]; [self.view addSubview:subtitle];
    [NSLayoutConstraint activateConstraints:@[
        [icon.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor], [icon.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor constant:-80],
        [icon.widthAnchor constraintEqualToConstant:72], [icon.heightAnchor constraintEqualToConstant:72],
        [title.topAnchor constraintEqualToAnchor:icon.bottomAnchor constant:22], [title.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:24], [title.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-24],
        [subtitle.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:12], [subtitle.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:32], [subtitle.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-32]
    ]];
}

@end

@implementation WQ3105DetailViewController {
    NSDictionary *_pkg;
}

- (instancetype)initWithPackage:(NSDictionary *)package
{
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) {
        _pkg = package;
        self.title = package[@"name"];
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAction target:self action:@selector(share)];
}

- (void)share
{
    UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:_pkg[@"packageFile"]]] applicationActivities:nil];
    share.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItem;
    [self presentViewController:share animated:YES completion:nil];
}

- (void)refresh
{
    NSDictionary *fresh = wq_3105_package(_pkg[@"path"]);
    if (fresh) _pkg = fresh;
    [self.tableView reloadData];
}

- (void)unlockWithCompletion:(void (^)(BOOL ok, NSString *error))completion
{
    UIAlertController *ask = [UIAlertController alertControllerWithTitle:WQLocalized(@"Unlock Package") message:WQLocalized(@"Enter the package password. It is not stored; only the content key is remembered on this device.") preferredStyle:UIAlertControllerStyleAlert];
    [ask addTextFieldWithConfigurationHandler:^(UITextField *field) { field.secureTextEntry = YES; field.placeholder = WQLocalized(@"Password"); }];
    [ask addAction:[UIAlertAction actionWithTitle:WQLocalized(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [ask addAction:[UIAlertAction actionWithTitle:WQLocalized(@"Unlock") style:UIAlertActionStyleDefault handler:^(UIAlertAction *__unused a) {
        NSString *password = ask.textFields.firstObject.text ?: @"";
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSDictionary *result = [WQ3105Package exportFile:self->_pkg[@"packageFile"]
                                                 toDirectory:[self->_pkg[@"path"] stringByAppendingPathComponent:kWQ3105Files]
                                                    password:password contentKey:nil];
            BOOL ok = [result[@"ok"] boolValue];
            if (ok) wq_3105_key_save(self->_pkg[@"packageID"], result[@"contentKey"]);
            dispatch_async(dispatch_get_main_queue(), ^{ completion(ok, result[@"error"]); });
        });
    }]];
    [self presentViewController:ask animated:YES completion:nil];
}

- (void)presentResult:(NSString *)title ok:(BOOL)ok message:(NSString *)message
{
    [self presentViewController:wq_3105_alert(ok ? title : WQLocalized(@"Failed"), ok ? nil : message, WQLocalized(@"OK")) animated:YES completion:nil];
    [self refresh];
}

- (void)confirm:(NSString *)title message:(NSString *)message action:(NSString *)actionTitle destructive:(BOOL)destructive run:(void (^)(void))run
{
    UIAlertController *ask = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [ask addAction:[UIAlertAction actionWithTitle:WQLocalized(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [ask addAction:[UIAlertAction actionWithTitle:actionTitle style:destructive ? UIAlertActionStyleDestructive : UIAlertActionStyleDefault handler:^(UIAlertAction *__unused a) { run(); }]];
    [self presentViewController:ask animated:YES completion:nil];
}

- (void)apply
{
    if (![self->_pkg[@"keyStored"] boolValue] && [self->_pkg[@"protected"] boolValue]) {
        [self unlockWithCompletion:^(BOOL ok, NSString *error) {
            if (!ok) [self presentResult:nil ok:NO message:error];
            else [self apply];
        }];
        return;
    }
    [self confirm:WQLocalized(@"Apply this patch?")
          message:WQLocalized(@"The package's files replace the target files in the app's data. Originals are backed up first. Close the target app before applying.")
           action:WQLocalized(@"Apply Patch") destructive:NO run:^{
        NSString *path = self->_pkg[@"path"];
        wq_3105_run(WQLocalized(@"Applying"), self->_pkg[@"name"], ^BOOL(NSString **error) { return wq_3105_apply(path, error); },
                    ^(BOOL ok, NSString *message) {
            [self presentResult:WQLocalized(@"Applied") ok:ok message:message ?: WQLocalized(@"All patch files were written and the originals were backed up.")];
        });
    }];
}

- (void)restore
{
    [self confirm:WQLocalized(@"Restore original files?")
          message:WQLocalized(@"The files return to their state before the patch; files the patch created are removed. Close the target app first.")
           action:WQLocalized(@"Restore Originals") destructive:YES run:^{
        NSString *path = self->_pkg[@"path"];
        wq_3105_run(WQLocalized(@"Restoring"), self->_pkg[@"name"], ^BOOL(NSString **error) { return wq_3105_restore(path, error); },
                    ^(BOOL ok, NSString *message) {
            [self presentResult:WQLocalized(@"Restored") ok:ok message:message ?: WQLocalized(@"The original files were restored.")];
        });
    }];
}

- (void)reset
{
    [self confirm:WQLocalized(@"Reset files to the package?")
          message:WQLocalized(@"The current patched files are replaced with the package's files again. Close the target app first.")
           action:WQLocalized(@"Reset to Package") destructive:NO run:^{
        NSString *path = self->_pkg[@"path"];
        wq_3105_run(WQLocalized(@"Resetting"), self->_pkg[@"name"], ^BOOL(NSString **error) { return wq_3105_reset(path, error); },
                    ^(BOOL ok, NSString *message) {
            [self presentResult:WQLocalized(@"Reset") ok:ok message:message ?: WQLocalized(@"The patch files were reset to the package state.")];
        });
    }];
}

- (void)deletePackage
{
    [self confirm:WQLocalized(@"Delete this package?")
          message:WQLocalized(@"The .3105 package and its remembered key are removed. Restore its originals first if it is active.")
           action:WQLocalized(@"Delete Package") destructive:YES run:^{
        NSString *error = nil;
        BOOL ok = wq_3105_delete(self->_pkg[@"path"], &error);
        if (!ok) [self presentResult:nil ok:NO message:error];
        else [self.navigationController popViewControllerAnimated:YES];
    }];
}

- (void)openFiles
{
    [self.navigationController pushViewController:[[WQDirViewController alloc] initWithPath:self->_pkg[@"path"] title:self->_pkg[@"name"]] animated:YES];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)__unused tableView { return 3; }

- (NSInteger)tableView:(UITableView *)__unused tableView numberOfRowsInSection:(NSInteger)section
{
    if (section == 0) return 4;
    if (section == 1) return 5;
    return (NSInteger)[self->_pkg[@"rules"] count];
}

- (NSString *)tableView:(UITableView *)__unused tableView titleForHeaderInSection:(NSInteger)section
{
    return section == 0 ? WQLocalized(@"Information") : section == 1 ? WQLocalized(@"Actions") : WQLocalized(@"Files");
}

- (NSString *)tableView:(UITableView *)__unused tableView titleForFooterInSection:(NSInteger)section
{
    if (section == 0 && [self->_pkg[@"protected"] boolValue])
        return WQLocalized(@"This package is password protected. After a successful unlock, this device remembers the content key, not the password.");
    if (section == 1) return WQLocalized(@"Apply is only available while the patch is not active. Restore puts the original files back; Reset writes the package's files again.");
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"d"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"d"];
    UIListContentConfiguration *c = [UIListContentConfiguration subtitleCellConfiguration];
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.textLabel.textColor = UIColor.labelColor;
    BOOL applied = [self->_pkg[@"applied"] boolValue];
    if (indexPath.section == 0) {
        if (indexPath.row == 0) { c.text = self->_pkg[@"name"]; c.secondaryText = WQLocalized(@"Name"); }
        else if (indexPath.row == 1) { c.text = [self->_pkg[@"author"] length] ? self->_pkg[@"author"] : WQLocalized(@"Unknown"); c.secondaryText = WQLocalized(@"Author"); }
        else if (indexPath.row == 2) {
            c.text = applied ? WQLocalized(@"Active") : WQLocalized(@"Not applied");
            c.secondaryText = WQLocalized(@"Status");
            c.textProperties.color = applied ? UIColor.systemGreenColor : UIColor.secondaryLabelColor;
        } else {
            NSArray *bundles = self->_pkg[@"bundles"];
            c.text = [bundles componentsJoinedByString:@", "];
            c.secondaryText = WQLocalized(@"Target Apps");
            c.textProperties.numberOfLines = 0;
        }
    } else if (indexPath.section == 1) {
        NSArray *titles = @[ WQLocalized(@"Apply Patch"), WQLocalized(@"Restore Originals"), WQLocalized(@"Reset to Package"),
                             WQLocalized(@"Open Package Files"), WQLocalized(@"Delete Package") ];
        NSArray *symbols = @[ @"bolt.fill", @"arrow.uturn.backward.circle", @"arrow.clockwise.circle", @"folder", @"trash" ];
        c.text = titles[indexPath.row];
        c.secondaryText = nil;
        c.image = [UIImage systemImageNamed:symbols[indexPath.row]];
        BOOL disabled = (indexPath.row == 0 && applied) || (indexPath.row == 1 && !applied) || (indexPath.row == 2 && !applied);
        c.textProperties.color = indexPath.row == 4 ? UIColor.systemRedColor : disabled ? UIColor.secondaryLabelColor : UIColor.labelColor;
        c.imageProperties.tintColor = indexPath.row == 4 ? UIColor.systemRedColor : tableView.tintColor;
        cell.selectionStyle = disabled ? UITableViewCellSelectionStyleNone : UITableViewCellSelectionStyleDefault;
        cell.userInteractionEnabled = !disabled;
        cell.contentConfiguration = c;
        return cell;
    } else {
        NSDictionary *rule = self->_pkg[@"rules"][indexPath.row];
        c.text = rule[@"relativePath"];
        c.secondaryText = [NSString stringWithFormat:@"%@ · %@", rule[@"bundleID"], wq_3105_format_size([rule[@"size"] unsignedLongLongValue])];
        c.textProperties.numberOfLines = 0;
        c.secondaryTextProperties.color = UIColor.secondaryLabelColor;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    cell.contentConfiguration = c;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section != 1) return;
    switch (indexPath.row) {
        case 0: [self apply]; break;
        case 1: [self restore]; break;
        case 2: [self reset]; break;
        case 3: [self openFiles]; break;
        case 4: [self deletePackage]; break;
        default: break;
    }
}

@end

#pragma mark - Entry points

static void wq_3105_set_category(NSString *workspacePath, NSString *category)
{
    if (!workspacePath.length || !category.length) return;
    NSString *manifestPath = [workspacePath stringByAppendingPathComponent:kWQ3105Manifest];
    NSDictionary *manifest = wq_3105_read_plist(manifestPath);
    if (!manifest) return;
    NSMutableDictionary *updated = [manifest mutableCopy];
    updated[@"category"] = category;
    wq_3105_write_plist(updated, manifestPath);
}

static void wq_3105_show_import_result(UIViewController *host, NSDictionary *result, NSURL *url, NSString *password)
{
    if (![result[@"ok"] boolValue]) {
        BOOL wrongPassword = [result[@"error"] containsString:@"password"];
        if (password != nil && wrongPassword) {
            UIAlertController *ask = [UIAlertController alertControllerWithTitle:WQLocalized(@"Wrong Password")
                                                                        message:result[@"error"]
                                                                 preferredStyle:UIAlertControllerStyleAlert];
            [ask addTextFieldWithConfigurationHandler:^(UITextField *field) { field.secureTextEntry = YES; field.placeholder = WQLocalized(@"Password"); }];
            [ask addAction:[UIAlertAction actionWithTitle:WQLocalized(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
            [ask addAction:[UIAlertAction actionWithTitle:WQLocalized(@"Import") style:UIAlertActionStyleDefault handler:^(UIAlertAction *__unused a) {
                NSString *path = url.path;
                NSString *next = ask.textFields.firstObject.text ?: @"";
                dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                    NSDictionary *again = [WQ3105Package importFile:path intoDirectory:wq_3105_root() password:next contentKey:nil];
                    dispatch_async(dispatch_get_main_queue(), ^{ wq_3105_show_import_result(host, again, url, next); });
                });
            }]];
            [host presentViewController:ask animated:YES completion:nil];
            return;
        }
        [host presentViewController:wq_3105_alert(WQLocalized(@"3105 Import Failed"), result[@"error"] ?: WQLocalized(@"This is not a valid .3105 patch package."), WQLocalized(@"OK")) animated:YES completion:nil];
        return;
    }
    wq_3105_key_save(result[@"packageID"], result[@"contentKey"]);
    NSArray *categories = @[ @"Cache", @"Avatar", @"Skin", @"External", @"Holograma", @"Tutoriais" ];
    NSString *category = [categories containsObject:host.title] ? host.title : @"Avatar";
    wq_3105_set_category(result[@"workspacePath"], category);
    wq_log(@"3105: imported %@ (%lu files)", result[@"name"], (unsigned long)[result[@"rules"] unsignedIntegerValue]);
    NSDictionary *info = wq_3105_package(result[@"workspacePath"]);
    if (host.navigationController) {
        [host.navigationController pushViewController:[WQ3105PackagesViewController new] animated:YES];
        if (info) [host.navigationController pushViewController:[[WQ3105DetailViewController alloc] initWithPackage:info] animated:YES];
        return;
    }
    UIViewController *list = [WQ3105PackagesViewController new];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:list];
    __weak UINavigationController *weakNav = nav;
    list.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone primaryAction:[UIAction actionWithHandler:^(UIAction *__unused a) {
        [weakNav dismissViewControllerAnimated:YES completion:nil];
    }]];
    [host presentViewController:nav animated:YES completion:nil];
}

void wq_3105_present_import(UIViewController *host, NSURL *url)
{
    if (!host || !url.isFileURL) return;
    BOOL scoped = [url startAccessingSecurityScopedResource];
    NSString *path = [[NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID UUID].UUIDString] stringByAppendingPathExtension:@"3105"];
    NSError *copyError = nil;
    if (![[NSFileManager defaultManager] copyItemAtURL:url toURL:[NSURL fileURLWithPath:path] error:&copyError]) {
        if (scoped) [url stopAccessingSecurityScopedResource];
        [host presentViewController:wq_3105_alert(WQLocalized(@"3105 Import Failed"), copyError.localizedDescription ?: WQLocalized(@"The selected file could not be copied."), WQLocalized(@"OK")) animated:YES completion:nil];
        return;
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSDictionary *summary = [WQ3105Package inspectFile:path];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (![summary[@"ok"] boolValue]) {
                if (scoped) [url stopAccessingSecurityScopedResource];
                [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
                [host presentViewController:wq_3105_alert(WQLocalized(@"Invalid 3105 Package"), summary[@"error"] ?: WQLocalized(@"This is not a valid .3105 patch package."), WQLocalized(@"OK")) animated:YES completion:nil];
                return;
            }
            void (^run)(NSString *) = ^(NSString *password) {
                dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                    NSDictionary *result = [WQ3105Package importFile:path intoDirectory:wq_3105_root() password:password contentKey:nil];
                    dispatch_async(dispatch_get_main_queue(), ^{
                        if (scoped) [url stopAccessingSecurityScopedResource];
                        [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
                        wq_3105_show_import_result(host, result, url, password);
                    });
                });
            };
            if (![summary[@"protected"] boolValue]) { run(nil); return; }
            UIAlertController *ask = [UIAlertController alertControllerWithTitle:WQLocalized(@"Unlock 3105 Package")
                                                                        message:WQLocalized(@"Enter the package password. It is not stored.")
                                                                 preferredStyle:UIAlertControllerStyleAlert];
            [ask addTextFieldWithConfigurationHandler:^(UITextField *field) { field.secureTextEntry = YES; field.placeholder = WQLocalized(@"Password"); }];
            [ask addAction:[UIAlertAction actionWithTitle:WQLocalized(@"Cancel") style:UIAlertActionStyleCancel handler:^(UIAlertAction *__unused a) {
                if (scoped) [url stopAccessingSecurityScopedResource];
                [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
            }]];
            [ask addAction:[UIAlertAction actionWithTitle:WQLocalized(@"Import") style:UIAlertActionStyleDefault handler:^(UIAlertAction *__unused a) {
                run(ask.textFields.firstObject.text ?: @"");
            }]];
            [host presentViewController:ask animated:YES completion:nil];
        });
    });
}

UIViewController *wq_3105_packages_screen(void)
{
    return [WQ3105PackagesViewController new];
}
