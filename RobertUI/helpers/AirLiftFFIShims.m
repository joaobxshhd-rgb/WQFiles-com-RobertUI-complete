#import <Foundation/Foundation.h>
#include <stdint.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>

typedef void (*ALLogCallback)(void *ctx, const char *msg);

void al_string_free(char *p) {
    if (p) free(p);
}

int32_t al_log_init(ALLogCallback cb, void *ctx) {
    (void)cb; (void)ctx;
    return 0;
}

// Matches ThreeOneOSFive/libs/airlift.h used by PatchTransaction.swift
int32_t al_exploit_write_dir(const char *pairing_path,
                             const char *source_dir,
                             const char *target_dir,
                             ALLogCallback log_cb,
                             void *ctx,
                             char **out_error) {
    (void)pairing_path; (void)source_dir; (void)target_dir;
    (void)log_cb; (void)ctx;
    if (out_error) *out_error = strdup("AirLift FFI not linked in this WQ build");
    return 1;
}

int32_t al_exploit_inject_folder(const char *pairing_path,
                                 const char *folder_path,
                                 const char *target_parent_dir,
                                 const char *dest_name,
                                 ALLogCallback log_cb,
                                 void *ctx,
                                 char **out_error) {
    (void)pairing_path; (void)folder_path; (void)target_parent_dir; (void)dest_name;
    (void)log_cb; (void)ctx;
    if (out_error) *out_error = strdup("AirLift FFI not linked in this WQ build");
    return 1;
}

int32_t al_find_app_container(const char *pairing_path,
                              const char *bundle_id,
                              ALLogCallback log_cb,
                              void *ctx,
                              char **out_container,
                              char **out_error) {
    (void)pairing_path; (void)bundle_id; (void)log_cb; (void)ctx;
    if (out_container) *out_container = NULL;
    if (out_error) *out_error = strdup("AirLift FFI not linked in this WQ build");
    return 1;
}

int32_t al_device_respring(const char *pairing_path,
                          ALLogCallback log_cb,
                          void *ctx,
                          char **out_error) {
    (void)pairing_path; (void)log_cb; (void)ctx;
    if (out_error) *out_error = strdup("AirLift FFI not linked in this WQ build");
    return 1;
}

int32_t al_passthm_extract(const char *archive_path, const char *dest_dir) {
    (void)archive_path; (void)dest_dir;
    return 1;
}

int32_t al_zip_extract_all(const char *archive_path, const char *dest_dir) {
    (void)archive_path; (void)dest_dir;
    return 1;
}
