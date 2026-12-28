#import "WQAccess.h"
#import "WQHotdog.h"
#import "WQLaunchServices.h"
#import "WQApps.h"
#import "WQCore.h"

#import <CoreFoundation/CoreFoundation.h>
typedef struct CF_BRIDGED_TYPE(id) __SecTask *SecTaskRef;
SecTaskRef _Nullable SecTaskCreateFromSelf(CFAllocatorRef _Nullable allocator) CF_RETURNS_RETAINED;
CFTypeRef _Nullable SecTaskCopyValueForEntitlement(SecTaskRef _Nonnull task, CFStringRef _Nonnull entitlement, CFErrorRef _Nullable * _Nullable error) CF_RETURNS_RETAINED;

#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

int64_t worse_query(NSString * _Nonnull path, NSString * _Nonnull group, bool alt_flags, bool create_dir);
void worse_query_release(int64_t handle);
NSString * _Nullable MCMActivateContainerPath(int mode, NSString * _Nonnull bundleID, bool create, NSString * _Nullable * _Nullable errorOut);

int sandbox_access_is_active(void);
int kexploit_run(void);
int sandbox_escape_run(void);
int kexploit_opa334(void);
int sandbox_escape(void * _Nullable self_proc);
void * _Nullable kutils_self_proc(void);

NSString * _Nonnull DisplayIdentityAttestationToken(void);
NSURL * _Nullable DisplayIdentityAttributionURL(void);
int wallpaper_zip_extract_entry(const char * _Nonnull zip_path, const char * _Nonnull entry, const char * _Nonnull out_path);

typedef void (*ALLogCallback)(void * _Nullable ctx, const char * _Nullable msg);

void al_string_free(char * _Nullable p);
int32_t al_log_init(ALLogCallback _Nullable cb, void * _Nullable ctx);

int32_t al_exploit_write_dir(const char * _Nullable pairing_path,
                             const char * _Nullable source_dir,
                             const char * _Nullable target_dir,
                             ALLogCallback _Nullable log_cb,
                             void * _Nullable ctx,
                             char * _Nullable * _Nullable out_error);

int32_t al_exploit_inject_folder(const char * _Nullable pairing_path,
                                 const char * _Nullable folder_path,
                                 const char * _Nullable target_parent_dir,
                                 const char * _Nullable dest_name,
                                 ALLogCallback _Nullable log_cb,
                                 void * _Nullable ctx,
                                 char * _Nullable * _Nullable out_error);

int32_t al_find_app_container(const char * _Nullable pairing_path,
                              const char * _Nullable bundle_id,
                              ALLogCallback _Nullable log_cb,
                              void * _Nullable ctx,
                              char * _Nullable * _Nullable out_container,
                              char * _Nullable * _Nullable out_error);

int32_t al_device_respring(const char * _Nullable pairing_path,
                          ALLogCallback _Nullable log_cb,
                          void * _Nullable ctx,
                          char * _Nullable * _Nullable out_error);

int32_t al_passthm_extract(const char * _Nullable archive_path, const char * _Nullable dest_dir);
int32_t al_zip_extract_all(const char * _Nullable archive_path, const char * _Nullable dest_dir);
