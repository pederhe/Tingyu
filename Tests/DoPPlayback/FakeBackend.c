#include "FakeBackend.h"
#include <assert.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>

struct TYAudio { int flag; };
struct TYPCM { uint32_t remaining; };
static pthread_mutex_t mutex = PTHREAD_MUTEX_INITIALIZER;
#define LOCK() pthread_mutex_lock(&mutex)
#define UNLOCK() pthread_mutex_unlock(&mutex)
static Stats stats;
static int rejectOpen, rejectBegin;
static bool held, shortWrite, detached;
static uint64_t start, limit, period;
enum { capacity = 65536 };

void fakeReset(uint64_t firstFrame, int openError, int beginError, bool stall, bool failWrite) {
    LOCK();
    assert(stats.created == stats.destroyed);
    stats = (Stats){0};
    start = firstFrame;
    limit = period = 0;
    rejectOpen = openError;
    rejectBegin = beginError;
    held = stall;
    shortWrite = failWrite;
    detached = false;
    UNLOCK();
}
void fakeAdvance(uint64_t n) {
    LOCK();
    assert(held && stats.started && stats.played + n <= stats.frames);
    stats.played += n;
    if (limit && stats.played>limit) stats.played=limit;
    UNLOCK();
}
void fakeDisconnect(void) { LOCK(); detached = true; UNLOCK(); }
Stats fakeStats(void) { LOCK(); Stats snapshot = stats; UNLOCK(); return snapshot; }

uint32_t tyDevices(uint32_t *devices, uint32_t max) {
    if (max < 2) return 0;
    devices[0] = 1; devices[1] = 2; return 2;
}
uint32_t tyDefault(void) { return 2; }
bool tyIdentity(uint32_t id, char *uid, char *name, uint32_t bytes) {
    if (id != 1 && id != 2) return false;
    strlcpy(uid, id == 1 ? "fake-usb" : "other", bytes);
    strlcpy(name, id == 1 ? "DX5 II" : "Internal", bytes);
    return true;
}
bool tySupports(uint32_t id, double rate) { return rate == 44100 || tyCanDoP(id, rate); }
double tyRate(uint32_t id) { return 44100; }
bool tyCanDoP(uint32_t id, double rate) {
    return id == 1 && (rate == 176400 || rate == 352800 || rate == 705600);
}

TYAudio *tyCreate(void) {
    LOCK(); ++stats.created; UNLOCK();
    return calloc(1, sizeof(TYAudio));
}
void tyDestroy(TYAudio *s) {
    free(s);
    LOCK(); ++stats.destroyed; UNLOCK();
}
void tyCancel(TYAudio *s) { LOCK(); stats.cancelled++; UNLOCK(); }
bool tyCancelled(TYAudio *s) { return fakeStats().cancelled != 0; }
void tyLimit(TYAudio *s, uint64_t end) { LOCK(); limit=end; UNLOCK(); }
bool tyLimited(TYAudio *s) { LOCK(); bool active=limit!=0; UNLOCK(); return active; }
void fakePeriod(uint64_t len) { LOCK(); period=len; UNLOCK(); }
void tyGain(TYAudio *s, float v) { LOCK(); stats.gains++; UNLOCK(); }
int tyConfigure(TYAudio *s, uint32_t device, const char *uid, double rate, bool exclusive, bool match) {
    LOCK(); stats.pcmConfigs++; stats.rate = rate; UNLOCK();
    return 0;
}
int tyOpenDoP(TYAudio *s, uint32_t id, const char *uid, double rate) {
    LOCK();
    ++stats.opened;
    stats.rate = rate;
    int error = id != 1 || strcmp(uid, "fake-usb") ? 5 : !tyCanDoP(id, rate) ? 4 : rejectOpen;
    UNLOCK();
    return error;
}
uint32_t tyWriteDoP(TYAudio *s, const uint16_t *data, uint32_t n) {
    LOCK();
    assert(!stats.pcmConfigs && stats.opened == 1 && !rejectOpen);
    assert(n <= capacity - (stats.frames - stats.played));
    if (shortWrite) { UNLOCK(); return n - 1; }
    for (uint64_t i = 0; i < n; i++) {
        uint64_t frame = start + i + stats.frames;
        if (period) frame %= period;
        if (data[2 * i] != (uint16_t)(0x1234 + frame * 37) ||
            data[2 * i + 1] != (uint16_t)(0xAC83 + frame * 61)) ++stats.rejectedSamples;
    }
    stats.frames += n;
    if (!held && stats.started) stats.played = stats.frames;
    UNLOCK();
    return n;
}
double tyOutputRate(TYAudio *s) { return fakeStats().rate; }
int tyBegin(TYAudio *s) {
    LOCK();
    assert(stats.frames > 0);
    stats.started++;
    int err = rejectBegin;
    if (!err && !held) stats.played = stats.frames;
    UNLOCK();
    return err;
}
int tyHealth(TYAudio *s) {
    LOCK(); int status = detached ? 1 : 0; UNLOCK();
    return status;
}
void tyClose(TYAudio *s) { LOCK(); stats.closed++; stats.cancelled++; UNLOCK(); }
uint64_t tyPlayed(TYAudio *s) { return fakeStats().played; }
uint64_t tySubmitted(TYAudio *s) { return fakeStats().frames; }
uint32_t tySpace(TYAudio *s) {
    Stats s0 = fakeStats();
    return (uint32_t)(capacity - (s0.frames - s0.played));
}
void tyPut(TYAudio *s, const float *src, uint32_t frames) {
    LOCK();
    assert(!stats.opened && frames <= capacity - (stats.frames - stats.played));
    stats.pcmWrites++;
    stats.frames += frames;
    if (!held && stats.started) stats.played = stats.frames;
    UNLOCK();
}
uint32_t tyTailMS(TYAudio *s) { return 30; }

TYPCM *tyReadOpen(const char *path, double outputRate, double absoluteOffset) {
    LOCK(); stats.pcmReaders++; UNLOCK();
    TYPCM *reader=calloc(1,sizeof(TYPCM));
    reader->remaining=!strcmp(path,"/Volumes/Mock/long.wav")?31600:512;
    return reader;
}
int tyRead(TYPCM *d, float *out, uint32_t count) {
    if (!d->remaining) return 0;
    unsigned n=count<d->remaining?count:d->remaining;
    d->remaining-=n;
    memset(out, 0, n * 2 * sizeof(float));
    return (int)n;
}
void tyReadClose(TYPCM *d) { free(d); }
