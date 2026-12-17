#include "../../Sources/Audio/Audio.h"
// The test binary links no real audio implementation. All transport state is
// held in this process. Only one mock session runs at a time.
typedef struct {
    int network, stamps;
    int created, destroyed, opened, started, closed, cancelled;
    int pcmConfigs, pcmReaders, pcmWrites, rejectedSamples, gains;
    uint64_t frames, played;
    double rate;
} Stats;
void fakeReset(uint64_t firstFrame, int openError, int beginError, bool stall, bool failWrite);
void fakeAdvance(uint64_t frames);
void fakePeriod(uint64_t len);
void fakeNetwork(int lostStamps, int brokenReads, bool replace);
void fakeStarve(void);
void fakeDisconnect(void);
Stats fakeStats(void);
