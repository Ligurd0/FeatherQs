#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/input-event-codes.h>
#include <linux/input.h>
#include <math.h>
#include <poll.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/inotify.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#include <wayland-client.h>

#include "input-method-unstable-v2-client-protocol.h"

#define MAX_TOUCH_FDS 8
#define MAX_SLOTS 10
#define BITS_PER_LONG (sizeof(unsigned long) * 8)
#define NBITS(x) ((((x) - 1) / BITS_PER_LONG) + 1)

static volatile sig_atomic_t g_running = 1;

static void handle_signal(int sig) {
    (void)sig;
    g_running = 0;
}

static bool test_bit(unsigned long *array, unsigned int bit) {
    return (array[bit / BITS_PER_LONG] & (1UL << (bit % BITS_PER_LONG))) != 0;
}

static double clamp01(double v) {
    if (v < 0.0) return 0.0;
    if (v > 1.0) return 1.0;
    return v;
}

static int64_t now_ms(void) {
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) return 0;
    return (int64_t)ts.tv_sec * 1000LL + (int64_t)(ts.tv_nsec / 1000000LL);
}

struct slot_state {
    bool active;
    double x;
    double y;
};

struct touch_dev {
    int fd;
    dev_t rdev;
    ino_t ino;
    int32_t min_x;
    int32_t max_x;
    int32_t min_y;
    int32_t max_y;
    bool has_mt;

    int current_slot;
    struct slot_state slots[MAX_SLOTS];
    double st_x;
    double st_y;
    bool st_active;

    bool touching;
    bool pending_down;
    bool pending_up;
    int max_fingers;
    int64_t touch_down_ms;
    double start_nx;
    double start_ny;
    double curr_nx;
    double curr_ny;
    double max_travel;
    bool emitted_down;
};

struct state {
    struct wl_display *display;
    struct wl_registry *registry;
    struct wl_compositor *compositor;
    struct wl_seat *seat;
    struct zwp_input_method_manager_v2 *im_mgr;
    struct zwp_input_method_v2 *im;
    struct wl_surface *popup_surface;
    struct zwp_input_popup_surface_v2 *im_popup;

    bool active;
    bool pending_active;
    bool saw_activate;
    bool saw_deactivate;
    bool unavailable;

    bool has_rect;
    int32_t rx;
    int32_t ry;
    int32_t rw;
    int32_t rh;
    int surr_len;

    int64_t last_touch_ms;
    double last_touch_nx;
    double last_touch_ny;
    double last_touch_travel;
    int64_t touch_window_ms;
    bool probe_only;
};

static double norm_x(const struct touch_dev *dev, double raw_x) {
    double span = (double)(dev->max_x - dev->min_x);
    if (span <= 0.0) return 0.5;
    return clamp01((raw_x - (double)dev->min_x) / span);
}

static double norm_y(const struct touch_dev *dev, double raw_y) {
    double span = (double)(dev->max_y - dev->min_y);
    if (span <= 0.0) return 0.5;
    return clamp01((raw_y - (double)dev->min_y) / span);
}

static int compute_active_point(const struct touch_dev *dev, double *out_nx, double *out_ny) {
    if (dev->has_mt) {
        int count = 0;
        double sum_x = 0.0;
        double sum_y = 0.0;
        for (int i = 0; i < MAX_SLOTS; i++) {
            if (dev->slots[i].active) {
                sum_x += dev->slots[i].x;
                sum_y += dev->slots[i].y;
                count++;
            }
        }
        if (count > 0) {
            *out_nx = norm_x(dev, sum_x / (double)count);
            *out_ny = norm_y(dev, sum_y / (double)count);
            return count;
        }
        return 0;
    }
    if (dev->st_active) {
        *out_nx = norm_x(dev, dev->st_x);
        *out_ny = norm_y(dev, dev->st_y);
        return 1;
    }
    return 0;
}

static void im_popup_rect(void *data, struct zwp_input_popup_surface_v2 *surface,
                          int32_t x, int32_t y, int32_t width, int32_t height) {
    (void)surface;
    struct state *st = data;
    st->has_rect = true;
    st->rx = x;
    st->ry = y;
    st->rw = width;
    st->rh = height;
}

static const struct zwp_input_popup_surface_v2_listener im_popup_listener = {
    .text_input_rectangle = im_popup_rect,
};

static void im_activate(void *data, struct zwp_input_method_v2 *im) {
    (void)im;
    struct state *st = data;
    st->pending_active = true;
    st->saw_activate = true;
}

static void im_deactivate(void *data, struct zwp_input_method_v2 *im) {
    (void)im;
    struct state *st = data;
    st->pending_active = false;
    st->saw_deactivate = true;
}

static void im_surrounding_text(void *data, struct zwp_input_method_v2 *im,
                                const char *text, uint32_t cursor, uint32_t anchor) {
    (void)im; (void)cursor; (void)anchor;
    struct state *st = data;
    st->surr_len = text ? (int)strlen(text) : 0;
}

static void im_text_change_cause(void *data, struct zwp_input_method_v2 *im, uint32_t cause) {
    (void)data; (void)im; (void)cause;
}

static void im_content_type(void *data, struct zwp_input_method_v2 *im,
                            uint32_t hint, uint32_t purpose) {
    (void)data; (void)im; (void)hint; (void)purpose;
}

static void im_done(void *data, struct zwp_input_method_v2 *im) {
    (void)im;
    struct state *st = data;
    if (st->probe_only) {
        st->saw_activate = false;
        st->saw_deactivate = false;
        return;
    }

    int64_t now = now_ms();
    bool recent_touch = (st->last_touch_ms > 0) && ((now - st->last_touch_ms) <= st->touch_window_ms);
    bool is_tap = st->last_touch_travel <= 0.04;

    if (!st->active && st->pending_active) {
        st->active = true;
        if (recent_touch && is_tap) {
            printf("SHOW %.4f %.4f %d %d %d %d %d %d\n",
                   st->last_touch_nx, st->last_touch_ny,
                   st->has_rect ? 1 : 0, st->rx, st->ry, st->rw, st->rh,
                   st->surr_len);
        } else {
            printf("ACTIVE_NONTOUCH\n");
        }
        fflush(stdout);
    } else if (st->active && !st->pending_active) {
        st->active = false;
        st->has_rect = false;
        st->rx = 0;
        st->ry = 0;
        st->rw = 0;
        st->rh = 0;
        st->surr_len = 0;
        printf("HIDE\n");
        fflush(stdout);
    } else if (st->active && st->pending_active && st->saw_activate) {
        if (recent_touch && is_tap) {
            printf("RETOUCH %.4f %.4f %d %d %d %d %d %d\n",
                   st->last_touch_nx, st->last_touch_ny,
                   st->has_rect ? 1 : 0, st->rx, st->ry, st->rw, st->rh,
                   st->surr_len);
            fflush(stdout);
        }
    }

    st->saw_activate = false;
    st->saw_deactivate = false;
}

static void im_unavailable(void *data, struct zwp_input_method_v2 *im) {
    (void)im;
    struct state *st = data;
    st->unavailable = true;
    printf("UNAVAILABLE\n");
    fflush(stdout);
}

static const struct zwp_input_method_v2_listener im_listener = {
    .activate = im_activate,
    .deactivate = im_deactivate,
    .surrounding_text = im_surrounding_text,
    .text_change_cause = im_text_change_cause,
    .content_type = im_content_type,
    .done = im_done,
    .unavailable = im_unavailable,
};

static void registry_global(void *data, struct wl_registry *registry,
                            uint32_t name, const char *interface, uint32_t version) {
    struct state *st = data;
    if (strcmp(interface, wl_seat_interface.name) == 0 && !st->seat) {
        st->seat = wl_registry_bind(registry, name, &wl_seat_interface, 1);
    } else if (strcmp(interface, wl_compositor_interface.name) == 0 && !st->compositor) {
        uint32_t v = version >= 4 ? 4 : version;
        st->compositor = wl_registry_bind(registry, name, &wl_compositor_interface, v);
    } else if (strcmp(interface, zwp_input_method_manager_v2_interface.name) == 0 && !st->im_mgr) {
        st->im_mgr = wl_registry_bind(registry, name, &zwp_input_method_manager_v2_interface, 1);
    }
}

static void registry_global_remove(void *data, struct wl_registry *registry, uint32_t name) {
    (void)data; (void)registry; (void)name;
}

static const struct wl_registry_listener registry_listener = {
    .global = registry_global,
    .global_remove = registry_global_remove,
};

static bool is_touchscreen_fd(int fd) {
    unsigned long prop_bits[NBITS(INPUT_PROP_MAX)] = {0};
    unsigned long ev_bits[NBITS(EV_MAX)] = {0};
    unsigned long key_bits[NBITS(KEY_MAX)] = {0};
    unsigned long abs_bits[NBITS(ABS_MAX)] = {0};

    if (ioctl(fd, EVIOCGPROP(sizeof(prop_bits)), prop_bits) < 0) return false;
    if (!test_bit(prop_bits, INPUT_PROP_DIRECT)) return false;

    if (ioctl(fd, EVIOCGBIT(0, sizeof(ev_bits)), ev_bits) < 0) return false;
    if (!test_bit(ev_bits, EV_KEY) || !test_bit(ev_bits, EV_ABS)) return false;

    if (ioctl(fd, EVIOCGBIT(EV_KEY, sizeof(key_bits)), key_bits) < 0) return false;
    if (!test_bit(key_bits, BTN_TOUCH)) return false;

    if (ioctl(fd, EVIOCGBIT(EV_ABS, sizeof(abs_bits)), abs_bits) < 0) return false;
    if (!test_bit(abs_bits, ABS_MT_POSITION_X)) return false;

    return true;
}

static void init_touch_device(struct touch_dev *dev, int fd, const struct stat *sb) {
    memset(dev, 0, sizeof(*dev));
    dev->fd = fd;
    dev->rdev = sb ? sb->st_rdev : 0;
    dev->ino = sb ? sb->st_ino : 0;
    dev->min_x = 0;
    dev->max_x = 1;
    dev->min_y = 0;
    dev->max_y = 1;

    struct input_absinfo abs_x, abs_y;
    if (ioctl(fd, EVIOCGABS(ABS_MT_POSITION_X), &abs_x) == 0 &&
        ioctl(fd, EVIOCGABS(ABS_MT_POSITION_Y), &abs_y) == 0 &&
        abs_x.maximum > abs_x.minimum && abs_y.maximum > abs_y.minimum) {
        dev->min_x = abs_x.minimum;
        dev->max_x = abs_x.maximum;
        dev->min_y = abs_y.minimum;
        dev->max_y = abs_y.maximum;
        dev->has_mt = true;
    } else if (ioctl(fd, EVIOCGABS(ABS_X), &abs_x) == 0 &&
               ioctl(fd, EVIOCGABS(ABS_Y), &abs_y) == 0 &&
               abs_x.maximum > abs_x.minimum && abs_y.maximum > abs_y.minimum) {
        dev->min_x = abs_x.minimum;
        dev->max_x = abs_x.maximum;
        dev->min_y = abs_y.minimum;
        dev->max_y = abs_y.maximum;
        dev->has_mt = false;
    }
    dev->curr_nx = 0.5;
    dev->curr_ny = 0.5;
    dev->start_nx = 0.5;
    dev->start_ny = 0.5;
}

static bool has_touch_device(const struct touch_dev devs[MAX_TOUCH_FDS], int count, dev_t rdev, ino_t ino) {
    for (int i = 0; i < count; i++) {
        if (devs[i].rdev == rdev && devs[i].ino == ino) return true;
    }
    return false;
}

static void close_touch_device(struct touch_dev devs[MAX_TOUCH_FDS], int *count, int idx) {
    if (idx < 0 || idx >= *count) return;
    close(devs[idx].fd);
    for (int i = idx; i < *count - 1; i++) {
        devs[i] = devs[i + 1];
    }
    (*count)--;
}

static void scan_touch_devices(struct touch_dev devs[MAX_TOUCH_FDS], int *count, bool log_found) {
    DIR *dir = opendir("/dev/input");
    if (!dir) return;

    struct dirent *ent;
    while ((ent = readdir(dir)) != NULL && *count < MAX_TOUCH_FDS) {
        if (strncmp(ent->d_name, "event", 5) != 0) continue;

        char path[280];
        snprintf(path, sizeof(path), "/dev/input/%s", ent->d_name);

        struct stat sb;
        if (stat(path, &sb) != 0) continue;
        if (has_touch_device(devs, *count, sb.st_rdev, sb.st_ino)) continue;

        int fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
        if (fd < 0) continue;

        struct stat fsb;
        if (fstat(fd, &fsb) != 0 || has_touch_device(devs, *count, fsb.st_rdev, fsb.st_ino)) {
            close(fd);
            continue;
        }

        if (is_touchscreen_fd(fd)) {
            init_touch_device(&devs[*count], fd, &fsb);
            if (log_found) {
                char name[128] = "unknown";
                ioctl(fd, EVIOCGNAME(sizeof(name)), name);
                printf("TOUCH_DEVICE %s %s (x:%d..%d y:%d..%d mt:%d)\n",
                       path, name,
                       devs[*count].min_x, devs[*count].max_x,
                       devs[*count].min_y, devs[*count].max_y,
                       devs[*count].has_mt ? 1 : 0);
            }
            (*count)++;
        } else {
            close(fd);
        }
    }
    closedir(dir);
}

static void handle_syn_report(struct state *st, struct touch_dev *dev) {
    int64_t now = now_ms();
    double nx = dev->curr_nx;
    double ny = dev->curr_ny;
    int fingers = compute_active_point(dev, &nx, &ny);

    if (fingers > 0) {
        dev->curr_nx = nx;
        dev->curr_ny = ny;
        if (fingers > dev->max_fingers) {
            dev->max_fingers = fingers;
        }
    }

    if (dev->pending_down) {
        dev->pending_down = false;
        dev->touching = true;
        dev->emitted_down = false;
        dev->touch_down_ms = now;
        dev->max_fingers = fingers > 0 ? fingers : 1;
        dev->max_travel = 0.0;
        if (fingers > 0) {
            dev->start_nx = nx;
            dev->start_ny = ny;
            dev->emitted_down = true;
            st->last_touch_ms = now;
            st->last_touch_nx = nx;
            st->last_touch_ny = ny;
            st->last_touch_travel = 0.0;
            printf("TOUCH_DOWN %.4f %.4f\n", nx, ny);
            fflush(stdout);
        }
    } else if (dev->touching && fingers > 0) {
        if (!dev->emitted_down) {
            dev->start_nx = nx;
            dev->start_ny = ny;
            dev->emitted_down = true;
            st->last_touch_ms = now;
            st->last_touch_nx = nx;
            st->last_touch_ny = ny;
            st->last_touch_travel = 0.0;
            printf("TOUCH_DOWN %.4f %.4f\n", nx, ny);
            fflush(stdout);
        } else {
            double d = hypot(nx - dev->start_nx, ny - dev->start_ny);
            if (d > dev->max_travel) dev->max_travel = d;
        }
    }

    if (dev->pending_up) {
        dev->pending_up = false;
        if (dev->touching) {
            int64_t dt = now - dev->touch_down_ms;

            st->last_touch_ms = now;
            st->last_touch_nx = dev->curr_nx;
            st->last_touch_ny = dev->curr_ny;
            st->last_touch_travel = dev->max_travel;

            if (dev->max_fingers == 1 && dt <= 450 && dev->max_travel <= 0.025 && st->active) {
                printf("TAP_ACTIVE %.4f %.4f %d %d %d %d %d %d\n",
                       dev->curr_nx, dev->curr_ny,
                       st->has_rect ? 1 : 0, st->rx, st->ry, st->rw, st->rh,
                       st->surr_len);
                fflush(stdout);
            }

            dev->touching = false;
            dev->emitted_down = false;
            dev->max_fingers = 0;
            dev->max_travel = 0.0;
        }
    }
}

static bool process_touch_events(struct state *st, struct touch_dev *dev) {
    struct input_event evs[64];
    for (;;) {
        ssize_t n = read(dev->fd, evs, sizeof(evs));
        if (n == 0) {
            return false;
        }
        if (n < 0) {
            if (errno == EINTR) continue;
            if (errno == EAGAIN || errno == EWOULDBLOCK) return true;
            return false;
        }
        int cnt = (int)(n / (ssize_t)sizeof(struct input_event));
        for (int j = 0; j < cnt; j++) {
            const struct input_event *ev = &evs[j];
            if (ev->type == EV_ABS) {
                if (ev->code == ABS_MT_SLOT) {
                    if (ev->value >= 0 && ev->value < MAX_SLOTS) {
                        dev->current_slot = ev->value;
                    }
                } else if (ev->code == ABS_MT_TRACKING_ID) {
                    dev->slots[dev->current_slot].active = (ev->value >= 0);
                } else if (ev->code == ABS_MT_POSITION_X) {
                    dev->slots[dev->current_slot].x = (double)ev->value;
                } else if (ev->code == ABS_MT_POSITION_Y) {
                    dev->slots[dev->current_slot].y = (double)ev->value;
                } else if (ev->code == ABS_X) {
                    dev->st_x = (double)ev->value;
                } else if (ev->code == ABS_Y) {
                    dev->st_y = (double)ev->value;
                }
            } else if (ev->type == EV_KEY && ev->code == BTN_TOUCH) {
                if (ev->value == 1) {
                    dev->st_active = true;
                    dev->pending_down = true;
                } else if (ev->value == 0) {
                    dev->st_active = false;
                    dev->pending_up = true;
                }
            } else if (ev->type == EV_SYN && ev->code == SYN_REPORT) {
                handle_syn_report(st, dev);
            }
        }
    }
}

int main(int argc, char **argv) {
    struct state st;
    memset(&st, 0, sizeof(st));
    st.touch_window_ms = 900;

    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--probe") == 0) {
            st.probe_only = true;
        } else if (strcmp(argv[i], "--touch-window-ms") == 0 && i + 1 < argc) {
            long val = strtol(argv[++i], NULL, 10);
            if (val >= 100 && val <= 5000) st.touch_window_ms = val;
        }
    }

    signal(SIGINT, handle_signal);
    signal(SIGTERM, handle_signal);

    st.display = wl_display_connect(NULL);
    if (!st.display) {
        fprintf(stderr, "touch_osk_watcher: failed to connect to Wayland display\n");
        return 1;
    }

    st.registry = wl_display_get_registry(st.display);
    wl_registry_add_listener(st.registry, &registry_listener, &st);
    wl_display_roundtrip(st.display);

    if (!st.seat || !st.im_mgr) {
        fprintf(stderr, "touch_osk_watcher: missing wl_seat or zwp_input_method_manager_v2\n");
        if (st.im_mgr) zwp_input_method_manager_v2_destroy(st.im_mgr);
        if (st.compositor) wl_compositor_destroy(st.compositor);
        if (st.seat) wl_seat_destroy(st.seat);
        wl_registry_destroy(st.registry);
        wl_display_disconnect(st.display);
        return 1;
    }

    st.im = zwp_input_method_manager_v2_get_input_method(st.im_mgr, st.seat);
    zwp_input_method_v2_add_listener(st.im, &im_listener, &st);

    if (st.compositor) {
        st.popup_surface = wl_compositor_create_surface(st.compositor);
        if (st.popup_surface) {
            st.im_popup = zwp_input_method_v2_get_input_popup_surface(st.im, st.popup_surface);
            if (st.im_popup) {
                zwp_input_popup_surface_v2_add_listener(st.im_popup, &im_popup_listener, &st);
            }
        }
    }

    wl_display_roundtrip(st.display);

    struct touch_dev touch_devs[MAX_TOUCH_FDS];
    int touch_count = 0;
    scan_touch_devices(touch_devs, &touch_count, st.probe_only);

    if (st.probe_only) {
        printf("PROTOCOL zwp_input_method_manager_v2=ok\n");
        printf("POPUP_SURFACE=%s\n", st.im_popup ? "ok" : "unavailable");
        printf("INPUT_METHOD %s\n", st.unavailable ? "unavailable" : "available");
        printf("TOUCH_COUNT %d\n", touch_count);
        fflush(stdout);
        for (int i = 0; i < touch_count; i++) close(touch_devs[i].fd);
        if (st.im_popup) zwp_input_popup_surface_v2_destroy(st.im_popup);
        if (st.popup_surface) wl_surface_destroy(st.popup_surface);
        zwp_input_method_v2_destroy(st.im);
        zwp_input_method_manager_v2_destroy(st.im_mgr);
        if (st.compositor) wl_compositor_destroy(st.compositor);
        wl_seat_destroy(st.seat);
        wl_registry_destroy(st.registry);
        wl_display_disconnect(st.display);
        return st.unavailable ? 2 : 0;
    }

    if (st.unavailable) {
        for (int i = 0; i < touch_count; i++) close(touch_devs[i].fd);
        if (st.im_popup) zwp_input_popup_surface_v2_destroy(st.im_popup);
        if (st.popup_surface) wl_surface_destroy(st.popup_surface);
        zwp_input_method_v2_destroy(st.im);
        zwp_input_method_manager_v2_destroy(st.im_mgr);
        if (st.compositor) wl_compositor_destroy(st.compositor);
        wl_seat_destroy(st.seat);
        wl_registry_destroy(st.registry);
        wl_display_disconnect(st.display);
        return 2;
    }

    int inotify_fd = inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
    if (inotify_fd >= 0) {
        if (inotify_add_watch(inotify_fd, "/dev/input", IN_CREATE | IN_ATTRIB | IN_MOVED_TO) < 0) {
            close(inotify_fd);
            inotify_fd = -1;
        }
    }

    int wl_fd = wl_display_get_fd(st.display);
    struct pollfd pfds[2 + MAX_TOUCH_FDS];
    int rescan_retries = 0;
    int64_t rescan_deadline_ms = 0;

    while (g_running && !st.unavailable) {
        while (wl_display_prepare_read(st.display) != 0) {
            if (wl_display_dispatch_pending(st.display) < 0) {
                g_running = 0;
                break;
            }
        }
        if (!g_running) {
            wl_display_cancel_read(st.display);
            break;
        }

        if (wl_display_flush(st.display) < 0 && errno != EAGAIN) {
            wl_display_cancel_read(st.display);
            break;
        }

        pfds[0].fd = wl_fd;
        pfds[0].events = POLLIN;
        pfds[0].revents = 0;
        int nfds = 1;

        int inotify_idx = -1;
        if (inotify_fd >= 0) {
            inotify_idx = nfds;
            pfds[nfds].fd = inotify_fd;
            pfds[nfds].events = POLLIN;
            pfds[nfds].revents = 0;
            nfds++;
        }

        int touch_base = nfds;
        for (int i = 0; i < touch_count; i++) {
            pfds[nfds].fd = touch_devs[i].fd;
            pfds[nfds].events = POLLIN;
            pfds[nfds].revents = 0;
            nfds++;
        }

        int timeout_ms = -1;
        if (rescan_deadline_ms > 0) {
            int64_t remaining = rescan_deadline_ms - now_ms();
            timeout_ms = remaining > 1 ? (int)remaining : 1;
        }

        int ret = poll(pfds, (nfds_t)nfds, timeout_ms);
        if (ret < 0) {
            wl_display_cancel_read(st.display);
            if (errno == EINTR) continue;
            break;
        }

        if ((pfds[0].revents & (POLLERR | POLLHUP | POLLNVAL)) && !(pfds[0].revents & POLLIN)) {
            wl_display_cancel_read(st.display);
            break;
        } else if (pfds[0].revents & (POLLIN | POLLHUP | POLLERR)) {
            if (wl_display_read_events(st.display) < 0) break;
            if (wl_display_dispatch_pending(st.display) < 0) break;
        } else {
            wl_display_cancel_read(st.display);
        }

        if (inotify_idx >= 0 && (pfds[inotify_idx].revents & (POLLIN | POLLERR | POLLHUP | POLLNVAL))) {
            if (pfds[inotify_idx].revents & (POLLERR | POLLHUP | POLLNVAL)) {
                close(inotify_fd);
                inotify_fd = -1;
            } else {
                char buf[4096] __attribute__((aligned(__alignof__(struct inotify_event))));
                bool saw_event_node = false;
                for (;;) {
                    ssize_t n = read(inotify_fd, buf, sizeof(buf));
                    if (n <= 0) {
                        if (n < 0 && errno == EINTR) continue;
                        if (n < 0 && errno != EAGAIN && errno != EWOULDBLOCK) {
                            close(inotify_fd);
                            inotify_fd = -1;
                        }
                        break;
                    }
                    const char *ptr = buf;
                    while (ptr < buf + n) {
                        const struct inotify_event *ev = (const struct inotify_event *)ptr;
                        if (ev->len > 0 && strncmp(ev->name, "event", 5) == 0) {
                            saw_event_node = true;
                        }
                        ptr += sizeof(struct inotify_event) + ev->len;
                    }
                }
                if (saw_event_node) {
                    rescan_deadline_ms = now_ms() + 150;
                    if (rescan_retries <= 0) rescan_retries = 1;
                }
            }
        }

        for (int i = touch_count - 1; i >= 0; i--) {
            short rev = pfds[touch_base + i].revents;
            bool drop = false;
            if (rev & (POLLERR | POLLHUP | POLLNVAL)) {
                drop = true;
            } else if (rev & POLLIN) {
                if (!process_touch_events(&st, &touch_devs[i])) {
                    drop = true;
                }
            }
            if (drop) {
                close_touch_device(touch_devs, &touch_count, i);
                rescan_retries = 3;
                rescan_deadline_ms = now_ms() + 300;
            }
        }

        if (rescan_deadline_ms > 0 && now_ms() >= rescan_deadline_ms) {
            scan_touch_devices(touch_devs, &touch_count, false);
            if (touch_count > 0 || --rescan_retries <= 0) {
                rescan_retries = 0;
                rescan_deadline_ms = 0;
            } else {
                int64_t backoff = (rescan_retries == 2) ? 1000 : 2500;
                rescan_deadline_ms = now_ms() + backoff;
            }
        }
    }

    if (inotify_fd >= 0) close(inotify_fd);
    for (int i = 0; i < touch_count; i++) close(touch_devs[i].fd);
    if (st.im_popup) zwp_input_popup_surface_v2_destroy(st.im_popup);
    if (st.popup_surface) wl_surface_destroy(st.popup_surface);
    if (st.im) zwp_input_method_v2_destroy(st.im);
    if (st.im_mgr) zwp_input_method_manager_v2_destroy(st.im_mgr);
    if (st.compositor) wl_compositor_destroy(st.compositor);
    if (st.seat) wl_seat_destroy(st.seat);
    if (st.registry) wl_registry_destroy(st.registry);
    if (st.display) wl_display_disconnect(st.display);

    return st.unavailable ? 2 : 0;
}
