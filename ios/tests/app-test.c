#include "tinydroid_ios.h"
#include <stdio.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

static int tls, drawn, frames, failed;
static char next[1024];

static void log_msg(void *ctx, int32_t priority, const char *tag, const char *line) {
    if (!strcmp(tag, "TLSProbe") && strstr(line, "TLS_OK AndroidOpenSSL")) tls++;
    if (!strcmp(tag, "TLSProbe") || priority >= 6)
        fprintf(stderr, "%s %.400s\n", tag, line);
}
static void event(void *ctx, const char *name, const char *value) {
    if (!strcmp(name, "open")) snprintf(next, sizeof next, "%s", value);
    if (!strcmp(name, "drawn") && strstr(value, "io.tinydroid.tlsprobe/")) drawn++;
    if (!strcmp(name, "crash")) failed++;
}
static void frame(void *ctx, const uint8_t *pixels, int32_t x, int32_t y,
                  int32_t w, int32_t h, size_t stride, int32_t end) {
    if (x < 0 || y < 0 || w <= 0 || h <= 0 || x + w > 540 || y + h > 960 ||
        !pixels || stride < (size_t)w * 4) failed++;
    if (end) frames++;
}
int main(int argc, char **argv) {
    if (argc != 4) return 1;
    char error[1024] = {0}, path[2048] = {0};
    TdCallbacks cb = {NULL, frame, NULL, event, log_msg};
    for (int run = 0; run < 8; run++) {
        TdHandle *h = td_create(argv[1], argv[2], 540, 960, 240, "ru-RU",
                                "Asia/Yakutsk", 0, cb, error, sizeof error);
        if (!h) { fprintf(stderr, "%s\n", error); return 2; }
        if (!run) {
            int result = td_import_apk(h, argv[3], path, 1024);
            td_destroy(h);
            if (result) return 3;
            continue;
        }
        td_set_frame_limit(h, 30);
        next[0] = 0;
        frames = drawn = 0;
        int previous = tls;
        if (td_open(h, path)) return 4;
        time_t start = time(NULL);
        while (time(NULL) - start < 15 && !*next && !failed) {
            double ms = td_step(h, 8);
            if (ms < 0 || (tls > previous && drawn && frames)) break;
            if (ms > 1) usleep((ms > 16 ? 16 : ms) * 1000);
        }
        td_save(h);
        td_destroy(h);
        fprintf(stderr, "run=%d frames=%d drawn=%d tls=%d next=%s\n",
                run, frames, drawn, tls, next);
        if (failed || (!*next && (tls == previous || !drawn || !frames))) return 5;
        if (*next) snprintf(path, sizeof path, "%s", next);
        else if (run == 1)
            strcat(path, " intent:#Intent;action=android.intent.action.MAIN;"
                   "category=android.intent.category.LAUNCHER;component="
                   "io.tinydroid.tlsprobe/io.tinydroid.tlsprobe.Home;end");
    }
    if (tls < 6) return 6;
    fprintf(stderr, "PASS tls=%d\n", tls);
    return 0;
}
