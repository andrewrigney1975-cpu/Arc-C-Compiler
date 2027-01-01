#pragma once
#include <stddef.h>
typedef long clock_t;
typedef long long time_t;
struct tm { int tm_sec, tm_min, tm_hour, tm_mday, tm_mon, tm_year, tm_wday, tm_yday, tm_isdst; };
#define CLOCKS_PER_SEC 1000L
char *asctime(const struct tm *);
clock_t clock(void);
char *ctime(const time_t *);
double difftime(time_t, time_t);
struct tm *gmtime(const time_t *);
struct tm *localtime(const time_t *);
time_t mktime(struct tm *);
size_t strftime(char *restrict, size_t, const char *restrict, const struct tm *restrict);
time_t time(time_t *);
#if __STDC_VERSION__ >= 201112L
#define TIME_UTC 1
struct timespec { time_t tv_sec; long tv_nsec; };
struct __arccc_timeb { time_t time; unsigned short ms; short zone, dst; };
void _ftime64(struct __arccc_timeb *);
static int timespec_get(struct timespec *to, int base) {
    struct __arccc_timeb now;
    if (base != TIME_UTC) return 0;
    _ftime64(&now);
    to->tv_sec = now.time;
    to->tv_nsec = now.ms * 1000000L;
    return base;
}
#endif
#if __STDC_VERSION__ >= 202311L
#define __STDC_VERSION_TIME_H__ 202311L
time_t _mkgmtime64(struct tm *);
static time_t timegm(struct tm *t) { return _mkgmtime64(t); }
static struct tm *gmtime_r(const time_t *at, struct tm *to) { struct tm *t = gmtime(at); return t ? *to = *t, to : 0; }
static struct tm *localtime_r(const time_t *at, struct tm *to) { struct tm *t = localtime(at); return t ? *to = *t, to : 0; }
#endif
