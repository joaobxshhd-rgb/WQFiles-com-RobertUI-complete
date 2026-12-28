//
//  WQ3105.h
//  WQ Files
//
//  3105 patch packages (https://github.com/YangJiiii/3105): decode, import,
//  apply, restore originals and reset. Writes go through WQAccess, so the
//  originals are also kept in WQ Files' Backups.
//
//  GPL-3.0-or-later.
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// Swift codec (WQ3105.swift). Never returns nil; "ok" is NO on failure.
@interface WQ3105Package : NSObject
+ (NSDictionary *)inspectFile:(NSString *)path;
+ (NSDictionary *)exportFile:(NSString *)path toDirectory:(NSString *)dir
                    password:(nullable NSString *)password contentKey:(nullable NSString *)contentKey;
+ (NSDictionary *)importFile:(NSString *)path intoDirectory:(NSString *)directory
                    password:(nullable NSString *)password contentKey:(nullable NSString *)contentKey;
@end

// Documents/3105/<name>/<UUID>
FOUNDATION_EXPORT NSString *wq_3105_root(void);
// Every installed package, newest first (NSDictionary: path, name, author,
// packageID, applied, protected, ruleCount, size).
FOUNDATION_EXPORT NSArray<NSDictionary *> *_Nullable wq_3105_packages(NSString *_Nullable *_Nullable errorText);
FOUNDATION_EXPORT NSDictionary *_Nullable wq_3105_package(NSString *workspacePath);
// Writes the replacements into every target app container. Marks the package
// applied only when every rule succeeded; earlier writes are restored otherwise.
FOUNDATION_EXPORT BOOL wq_3105_apply(NSString *workspacePath, NSString *_Nullable *_Nullable errorText);
// Puts every original file back (and removes files the patch created).
FOUNDATION_EXPORT BOOL wq_3105_restore(NSString *workspacePath, NSString *_Nullable *_Nullable errorText);
// Writes the package's files again over the current ones (originals kept).
FOUNDATION_EXPORT BOOL wq_3105_reset(NSString *workspacePath, NSString *_Nullable *_Nullable errorText);
// Refused while applied.
FOUNDATION_EXPORT BOOL wq_3105_delete(NSString *workspacePath, NSString *_Nullable *_Nullable errorText);
// Imports `url` (asks for the password when needed) and shows the package.
FOUNDATION_EXPORT void wq_3105_present_import(UIViewController *host, NSURL *url);
FOUNDATION_EXPORT UIViewController *wq_3105_packages_screen(void);

NS_ASSUME_NONNULL_END
