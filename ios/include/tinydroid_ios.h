#ifndef TINYDROID_IOS_H
#define TINYDROID_IOS_H

#include <stddef.h>
#include <stdint.h>
#include <zlib.h>

#ifdef __APPLE__
#include <mach/mach.h>
// Physical footprint belongs to the entire iOS process, including the host.
static inline uint64_t td_memory_mb(void) {
    task_vm_info_data_t info = {0};
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    kern_return_t result = task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count);
    return result == KERN_SUCCESS ? info.phys_footprint / (1024 * 1024) : 0;
}
#endif

#ifdef __cplusplus
extern "C" {
#endif

typedef struct TdHandle TdHandle;

typedef void (*TdFrameCallback)(
    void *ctx,
    const uint8_t *rgba,
    int32_t x,
    int32_t y,
    int32_t w,
    int32_t h,
    size_t stride,
    int32_t is_last
);

typedef void (*TdAudioCallback)(void *ctx, const int16_t *pcm, size_t samples);
typedef void (*TdEventCallback)(void *ctx, const char *kind, const char *payload);
typedef void (*TdLogCallback)(void *ctx, int32_t prio, const char *tag, const char *msg);

typedef struct TdCallbacks {
    void *ctx;
    TdFrameCallback on_frame;
    TdAudioCallback on_audio;
    TdEventCallback on_event;
    TdLogCallback on_log;
} TdCallbacks;

TdHandle *td_create(
    const char *sys_dir,
    const char *data_dir,
    int32_t width,
    int32_t height,
    int32_t dpi,
    const char *locale,
    const char *tz,
    int32_t net_enabled,
    TdCallbacks callbacks,
    char *err_buf,
    size_t err_cap
);

int32_t td_open(TdHandle *h, const char *apk_guest_path);
double td_step(TdHandle *h, double budget_ms);
void td_touch(TdHandle *h, int32_t action, float x, float y);
void td_pointer(TdHandle *h, int32_t slot, int32_t action, float x, float y);
void td_device(TdHandle *h, const char *msg, const uint8_t *data, size_t len);
void td_turn(TdHandle *h);
void td_key(TdHandle *h, int32_t action, int32_t code, int32_t meta);
void td_text(TdHandle *h, const char *text);
void td_compose(TdHandle *h, const char *text);
void td_set_frame_limit(TdHandle *h, uint32_t fps);
void td_set_audio(TdHandle *h, int32_t enabled);
int32_t td_import_apk(TdHandle *h, const char *host_apk_path, char *out_guest_path, size_t out_cap);
void td_size(TdHandle *h, int32_t *out_w, int32_t *out_h);
void td_save(TdHandle *h);
void td_gc(TdHandle *h);
void td_destroy(TdHandle *h);

#ifdef __cplusplus
}
#endif

#endif // TINYDROID_IOS_H
