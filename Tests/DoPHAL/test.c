// Mock the HAL at the external API boundary. All code under test is the
// unmodified production file. None of the DoP calls reach the audio hardware.
#include <AudioToolbox/AudioToolbox.h>
#include <CoreAudio/CoreAudio.h>
#include <assert.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
typedef AudioStreamBasicDescription Format;
typedef AudioObjectPropertyAddress Property;
static struct {
    Format physical, client;
    UInt32 transport, running, muted, formatFlags, bits, listenerCount, writes;
    bool failedClient, failedListener, failStart, hasProc, separateRate, unreadableClient, unreadableHog;
    CFStringRef manufacturer, name;
    double maxRate, maxClientRate;
    float gain;
    pid_t owner;
    AudioDeviceIOProc proc;
    void *ctx;
} hal;

static void reset(void) {
    memset(&hal,0,sizeof(hal));
    hal.physical=(Format){44100,kAudioFormatLinearPCM,12,8,1,8,2,32,0};
    hal.client=hal.physical;
    hal.client.mFormatFlags=9;
    hal.transport=kAudioDeviceTransportTypeUSB;
    hal.manufacturer=CFSTR("Topping");
    hal.name=CFSTR("DX5 II");
    hal.maxRate=768000;
    hal.maxClientRate=705600;
    hal.owner=-1;
    hal.formatFlags=76;
    hal.bits=32;
    hal.gain=1;
}

static OSStatus copyValue(UInt32 *size,void *dst,const void *src,UInt32 count) {
    assert(*size>=count);
    memcpy(dst,src,count);
    *size=count;
    return noErr;
}
#define GIVE(type,value) do {type v=(value);return copyValue(size,result,&v,sizeof(v));} while(0)
static OSStatus getData(AudioObjectID d,const Property *a,UInt32 n,const void *q,UInt32 *size,void *result) {
    assert((d==10||d==11)&&!n&&!q);
    switch (a->mSelector) {
        case kAudioDevicePropertyTransportType: GIVE(UInt32,hal.transport);
        case kAudioDevicePropertyDeviceUID: GIVE(CFStringRef,CFRetain(CFSTR("USB-TEST")));
        case kAudioObjectPropertyManufacturer: GIVE(CFStringRef,CFRetain(hal.manufacturer));
        case kAudioObjectPropertyName: GIVE(CFStringRef,CFRetain(hal.name));
        case kAudioDevicePropertyDeviceIsAlive: GIVE(UInt32,1);
        case kAudioDevicePropertyHogMode:
            if (hal.unreadableHog) return -1;
            GIVE(pid_t,hal.owner);
        case kAudioDevicePropertyDeviceIsRunningSomewhere: GIVE(UInt32,hal.running);
        case kAudioDevicePropertyStreams: GIVE(AudioStreamID,11);
        case kAudioDevicePropertyNominalSampleRate: GIVE(Float64,hal.physical.mSampleRate);
        case kAudioDevicePropertyAvailableNominalSampleRates: GIVE(AudioValueRange,((AudioValueRange){44100,hal.maxRate}));
        case kAudioStreamPropertyAvailableVirtualFormats:
        case kAudioStreamPropertyAvailablePhysicalFormats: {
            Format f={176400,kAudioFormatLinearPCM,hal.formatFlags,8,1,8,2,hal.bits,0};
            double max=a->mSelector==kAudioStreamPropertyAvailableVirtualFormats ? hal.maxClientRate : 705600;
            GIVE(AudioStreamRangedDescription,((AudioStreamRangedDescription){f,{176400,max}}));
        }
        case kAudioStreamPropertyVirtualFormat:
            if (hal.unreadableClient) return -1;
            GIVE(Format,hal.client);
        case kAudioStreamPropertyPhysicalFormat: GIVE(Format,hal.physical);
        case kAudioDevicePropertyVolumeScalar: GIVE(Float32,hal.gain);
        case kAudioDevicePropertyMute: GIVE(UInt32,hal.muted);
        case kAudioDevicePropertyBufferFrameSize: GIVE(UInt32,512);
        case kAudioDevicePropertyLatency: GIVE(UInt32,20);
        default: abort();
    }
}

static OSStatus setData(AudioObjectID d,const Property *a,UInt32 n,const void *q,UInt32 size,const void *value) {
    assert((d==10||d==11)&&!n&&!q&&size);
    hal.writes++;
    if(a->mSelector==kAudioDevicePropertyHogMode) {
        assert(hal.owner==-1||hal.owner==getpid());
        hal.owner=hal.owner==-1?getpid():-1;
        return noErr;
    }
    assert(hal.owner==getpid());
    switch(a->mSelector) {
        case kAudioDevicePropertyNominalSampleRate:
            hal.physical.mSampleRate=hal.client.mSampleRate=*(const double *)value;
            break;
        case kAudioStreamPropertyPhysicalFormat:
            if (hal.separateRate && hal.physical.mSampleRate!=((const Format *)value)->mSampleRate) return -1;
            hal.physical=*(const Format *)value;
            hal.client.mSampleRate=hal.physical.mSampleRate;
            break;
        case kAudioStreamPropertyVirtualFormat:
            if(hal.failedClient) return -1;
            hal.client=*(const Format *)value;
            break;
        default: abort(); // no volume/mute writes
    }
    return noErr;
}

static OSStatus createProc(AudioDeviceID d,AudioDeviceIOProc proc,void *context,AudioDeviceIOProcID *id) {
    assert(d==10&&!hal.hasProc);
    hal.hasProc=true;
    hal.proc=proc;hal.ctx=context;
    *id=proc;
    return noErr;
}
static OSStatus registerListener(void) {
    if (hal.failedListener && hal.listenerCount==2) return -1;
    hal.listenerCount++; return noErr;
}
static OSStatus start(void) {
    assert(hal.owner==getpid()&&hal.listenerCount>0&&hal.hasProc&&!hal.running);
    if(hal.failStart) return -1;
    hal.running=1;return noErr;
}
#define AudioObjectHasProperty(d,p) ((void)(d),((p)->mSelector==kAudioDevicePropertyVolumeScalar||(p)->mSelector==kAudioDevicePropertyMute))
#define AudioObjectGetPropertyDataSize(d,p,n,q,s) ((void)(d),(void)(p),*(s)=4,noErr)
#define AudioObjectGetPropertyData getData
#define AudioObjectSetPropertyData setData
#define AudioObjectAddPropertyListener(d,p,callback,ctx) (registerListener())
#define AudioObjectRemovePropertyListener(d,p,callback,ctx) ((void)(d),(void)(p),assert(hal.listenerCount>0),hal.listenerCount--,noErr)
#define AudioDeviceCreateIOProcID createProc
#define AudioDeviceDestroyIOProcID(d,p) (assert(!hal.running && hal.hasProc),hal.hasProc=false,noErr)
#define AudioDeviceStart(d,p) (start())
#define AudioDeviceStop(d,p) (assert(hal.running),hal.running=0,noErr)
#define usleep(n) ((void)(n))
#include "../../Sources/Audio/Audio.c"

static uint32_t output[64];
static void renderFrames(uint32_t n,uint32_t channels) {
    assert(hal.running&&n<=32);
    memset(output,0xad,sizeof(output));
    AudioBufferList io={.mNumberBuffers=1,.mBuffers={{channels,n*8,output}}};
    AudioTimeStamp time={0};AudioBufferList input={0};
    assert(hal.proc(10,&time,&input,&time,&io,&time,hal.ctx)==noErr);
}
static void restored(TYAudio *s) {
    tyClose(s);
    assert(hal.owner==-1&&!hal.hasProc&&!hal.listenerCount&&!hal.running);
    assert(hal.physical.mSampleRate==44100&&hal.physical.mFormatFlags==12);
    assert(hal.client.mSampleRate==44100&&hal.client.mFormatFlags==9);
    tyDestroy(s);
}
static TYAudio *configure(double rate) {
    TYAudio *s=tyCreate();
    assert(tyCanDoP(10,rate)&&!hal.writes);
    assert(tyOpenDoP(s,10,"USB-TEST",rate)==0);
    assert(tySpace(s)>=rate*.38&&tyOutputRate(s)==rate);
    assert(hal.owner==getpid()&&hal.physical.mFormatFlags==hal.formatFlags);
    assert(hal.physical.mSampleRate==rate&&sameFormat(&hal.physical,&hal.client));
    return s;
}
static void packetTest(double rate, bool aligned24) {
    reset();
    if (aligned24) {hal.formatFlags=84;hal.bits=24;}
    TYAudio *s=configure(rate);
    tyGain(s,0);
    // Force wraparound and exercise different callback sizes.
    uint64_t base=s->capacity-1;
    atomic_store(&s->head,base);atomic_store(&s->tail,base);
    uint16_t words[]={0x1234,0xabcd,0xfedc,0x4567,0x0000,0xffff};
    assert(tyWriteDoP(s,words,3)==3&&tySubmitted(s)==base+3);
    assert(tyWriteDoP(s,words,s->capacity)==0);
    assert(s->dop->preamble==rate/10);
    s->dop->preamble=1;
    assert(tyBegin(s)==0);
    TYOutputInfo info=tyReadOutput(s);
    assert(info.carrierVerified && info.exclusive && info.hogKnown);
    assert(info.physical.bits==hal.bits && info.virtualFormat.bits==hal.bits);
    assert(!info.physical.floating && !info.virtualFormat.floating && info.virtualFormat.rate==rate);
    renderFrames(3,2);
    assert(output[0]==0x05696900&&output[1]==0x05696900);
    assert(output[2]==0xfa123400&&output[3]==0xfaabcd00);
    assert(output[4]==0x05fedc00&&output[5]==0x05456700);
    assert(tyPlayed(s)==base+2);
    renderFrames(2,2);
    assert(output[0]==0xfa000000&&output[1]==0xfaffff00);
    assert(output[2]==0x05696900&&output[3]==0x05696900);
    assert(tyPlayed(s)==base+3);
    renderFrames(1,2);
    assert(output[0]==0xfa696900&&tyPlayed(s)==base+3);
    tyGain(s,0.25f);
    assert(tyWriteDoP(s,words,2)==2);
    renderFrames(1,2);
    assert(output[0]==0x05123400&&output[1]==0x05abcd00);
    tyCancel(s);
    renderFrames(2,2);
    assert(output[0]==0xfa696900&&tyPlayed(s)==base+4);
    assert(tyWriteDoP(s,words,1)==0);
    restored(s);
}
static void seamTest(void) {
    // A single render callback spans the end of the first song (odd length).
    // The next song resumes the same marker phase with no inserted idle.
    reset();
    TYAudio *s=configure(176400);
    const uint16_t a[]={0x1234,0xabcd,0xfedc,0x4567,0x0000,0xffff};
    const uint16_t b[]={0x4567,0x789a,0x5478,0xa5b6};
    assert(tyWriteDoP(s,a,3)==3);
    s->dop->preamble=0;
    assert(tyBegin(s)==0);
    assert(tyWriteDoP(s,b,2)==2);
    renderFrames(5,2);
    assert(tyPlayed(s)==5);
    assert(output[4]==0x05000000&&output[5]==0x05ffff00);
    assert(output[6]==0xfa456700&&output[7]==0xfa789a00);
    assert(output[8]==0x05547800&&output[9]==0x05a5b600);
    assert(tyWriteDoP(s,a,3)==3);
    assert(tyWriteDoP(s,b,2)==2);
    tyLimit(s,8);
    renderFrames(5,2);
    assert(tyPlayed(s)==8&&tySubmitted(s)==10&&tyLimited(s));
    assert(output[4]==0xfa000000&&output[5]==0xfaffff00);
    assert(output[6]==0x05696900&&output[7]==0x05696900);
    assert(output[8]==0xfa696900&&output[9]==0xfa696900);
    renderFrames(2,2);
    assert(tyPlayed(s)==8&&output[0]==0x05696900);
    restored(s);

    // Stereo PCM uses the same limit. Exercise a seam across ring wrap.
    s=tyCreate();s->capacity=8;s->mask=7;
    s->ring=calloc(16,sizeof(float));s->smooth=1.0f;tyGain(s,1.0f);
    atomic_store(&s->head,6);atomic_store(&s->tail,6);
    const float first[]={0.1f,0.2f,0.3f,0.4f,0.5f,0.6f};
    const float second[]={0.7f,0.8f,0.9f,1.0f};
    float left[5],right[5];
    AudioBufferList *io=calloc(1,sizeof(AudioBufferList)+sizeof(AudioBuffer));
    io->mNumberBuffers=2;
    io->mBuffers[0]=(AudioBuffer){1,sizeof(left),left};
    io->mBuffers[1]=(AudioBuffer){1,sizeof(right),right};
    AudioUnitRenderActionFlags flags=0;
    for(int revoked=0;revoked<2;revoked++) {
        tyPut(s,first,3);
        uint64_t boundary=tySubmitted(s);
        tyPut(s,second,2);
        if(revoked) tyLimit(s,boundary);
        assert(render(s,&flags,NULL,0,5,io)==noErr);
        assert(tyPlayed(s)==boundary+(revoked?0:2));
        assert(left[2]==0.5f&&right[2]==0.6f);
        assert(left[3]==(revoked?0.0f:0.7f)&&right[4]==(revoked?0.0f:1.0f));
    }
    free(io);
    tyDestroy(s);
}
static void networkTest(void) {
    reset();
    TYAudio *s=tyCreate();
    tyNetwork(s,true);
    assert(tyOpenDoP(s,10,"USB-TEST",705600)==0);
    assert(s->capacity==4194304 && s->capacity*2*sizeof(uint16_t)==16*1024*1024);
    const uint16_t item[]={0x1234,0x789a};
    assert(tyWriteDoP(s,item,1)==1);
    s->dop->preamble=0;
    assert(tyBegin(s)==0);
    renderFrames(1,2);
    assert(output[0]==0x05123400);
    // A short gap retains DoP carrier and can recover.
    s->emptyFrames=1763998;
    renderFrames(1,2);
    assert(!tyStarved(s) && output[0]==0xfa696900);
    assert(tyWriteDoP(s,item,1)==1);
    renderFrames(1,2);
    assert(!s->emptyFrames && output[0]==0x05123400);
    s->emptyFrames=1763999;
    renderFrames(1,2);
    assert(tyStarved(s)&&tyHealth(s)==7&&tyPlayed(s)==2);
    assert(!tyWriteDoP(s,item,1));
    renderFrames(1,2);
    assert(output[0]==0x05696900&&tyPlayed(s)==2);
    restored(s);
    s=tyCreate();
    tyNetwork(s,true);
    s->rate=192000;s->device=10;
    planBuffer(s);
    assert(s->capacity==2097152 && s->capacity*2*sizeof(float)==16*1024*1024);
    s->ring=calloc(2*s->capacity,sizeof(float));
    s->emptyFrames=479999;
    float left=1,right=1;
    AudioBufferList *io=calloc(1,sizeof(AudioBufferList)+sizeof(AudioBuffer));
    io->mNumberBuffers=2;
    io->mBuffers[0]=(AudioBuffer){1,sizeof(left),&left};
    io->mBuffers[1]=(AudioBuffer){1,sizeof(right),&right};
    AudioUnitRenderActionFlags flags=0;
    assert(render(s,&flags,NULL,0,1,io)==noErr);
    assert(tyStarved(s)&&tyHealth(s)==7&&left==0&&right==0);
    const float pcm[]={0.75f,0.75f};
    tyPut(s,pcm,1);
    assert(tySubmitted(s)==0);
    free(io);tyDestroy(s);
}
static void rejected(int code,const char *uid,double rate) {
    TYAudio *s=tyCreate();
    assert(tyOpenDoP(s,10,uid,rate)==code);
    tyDestroy(s);
    assert(!hal.writes&&!hal.hasProc);
}
static void usbCarrierTest(void) {
    for (double rate=176400;rate<=352800;rate*=2) {
        reset();
        hal.manufacturer=CFSTR("Cayin");
        hal.name=CFSTR("Cayin RU7 Playback");
        hal.maxRate=384000;
        assert(tyCanDoP(10,176400) && tyCanDoP(10,352800) && !tyCanDoP(10,705600));
        rejected(4,"USB-TEST",705600);
        rejected(1,"",rate);
        TYAudio *s=configure(rate);
        assert(tyBegin(s)==0);
        renderFrames(1,2);
        assert(output[0]==0x05696900 && output[1]==0x05696900);
        restored(s);
    }
    // A different model advertises a high nominal rate but has no matching virtual format for DSD128.
    reset();hal.manufacturer=CFSTR("Other");hal.name=CFSTR("USB Audio");
    hal.maxClientRate=176400;
    assert(tyCanDoP(10,176400) && !tyCanDoP(10,352800));
    rejected(4,"USB-TEST",352800);
    TYAudio *s=configure(176400);
    assert(tyBegin(s)==0);
    hal.transport=kAudioDeviceTransportTypeBuiltIn;
    assert(tyHealth(s)==1);
    renderFrames(1,2);
    assert(!output[0] && !output[1]);
    hal.transport=kAudioDeviceTransportTypeUSB;
    restored(s);

    reset();hal.transport=kAudioDeviceTransportTypeBluetooth;
    assert(!tyCanDoP(10,176400));
    rejected(5,"USB-TEST",176400);
}
static void outputInfoTest(void) {
    reset();
    TYAudio *s=tyCreate();
    s->device=10;
    assert(!tyReadOutput(s).physical.bits);
    s->started=true;
    hal.owner=getpid();
    // RU7-style float PCM at the client, integer PCM on the device.
    hal.physical.mSampleRate=hal.client.mSampleRate=48000;
    TYOutputInfo info=tyReadOutput(s);
    assert(info.hogKnown && info.exclusive && !info.carrierVerified);
    assert(info.physical.bits==32 && !info.physical.floating && info.physical.channels==2);
    assert(info.virtualFormat.bits==32 && info.virtualFormat.floating && info.virtualFormat.rate==48000);
    hal.owner=-1;
    hal.physical.mBitsPerChannel=24;
    hal.unreadableClient=true;
    info=tyReadOutput(s);
    assert(info.hogKnown && !info.exclusive && !info.virtualFormat.bits && info.physical.bits==24);
    hal.unreadableHog=true;
    assert(!tyReadOutput(s).hogKnown && !hal.writes);
    tyCancel(s);
    assert(!tyReadOutput(s).physical.bits);
    tyDestroy(s);
}
static void integerTest(void) {
    reset();
    TYAudio *s=tyCreate();
    tyBuffer(s,30,32);
    assert(tyOpenInteger(s,10,"USB-TEST",176400,32)==0);
    assert(tySpace(s)==4194304 && tyOutputBits(s)==32);
    int32_t src[]={INT32_MIN,INT32_MAX,0,-1,1,0x12345679};
    assert(tyWriteInteger(s,src,3)==3 && !tyWriteDoP(s,(uint16_t*)src,3));
    assert(tyBegin(s)==0);
    assert(tyReadOutput(s).carrierVerified);
    hal.gain=.5f;
    assert(!tyReadOutput(s).carrierVerified);
    hal.gain=1;
    assert(tyReadOutput(s).carrierVerified);
    renderFrames(4,2);
    assert(!memcmp(src,output,sizeof(src)) && output[6]==0 && output[7]==0);
    assert(tyUnderruns(s)==1 && tyPlayed(s)==3);
    assert(tyWriteInteger(s,src,3)==3);
    tyCancel(s);
    renderFrames(3,2);
    for (int i=0;i<6;i++) assert(!output[i]);
    restored(s);
    reset();hal.formatFlags=84;hal.bits=24;
    s=tyCreate();assert(tyOpenInteger(s,10,"USB-TEST",176400,32)==4);restored(s);
    reset();hal.gain=.7f;
    s=tyCreate();assert(tyOpenInteger(s,10,"USB-TEST",176400,16)==6);restored(s);
}
static void soak(int hours) {
    reset();
    TYAudio *s=tyCreate();
    assert(tyOpenInteger(s,10,"USB-TEST",176400,32)==0);
    assert(tyBegin(s)==0);
    int32_t source[8192],dest[8192];
    for (int i=0;i<8192;i++) source[i]=(int32_t)(i*35834017u);
    AudioBufferList io={.mNumberBuffers=1,.mBuffers={{2,sizeof(dest),dest}}};
    AudioTimeStamp time={0};
    AudioBufferList input={0};
    uint64_t frames=(uint64_t)176400*3600*hours;
    for (uint64_t at=0;at<frames;at+=4096) {
        source[0]=(int32_t)at;
        assert(tyWriteInteger(s,source,4096)==4096);
        assert(hal.proc(10,&time,&input,&time,&io,&time,hal.ctx)==noErr);
        assert(!memcmp(source,dest,sizeof(dest)));
        assert(tyPlayed(s)==at+4096 && tySubmitted(s)==at+4096 && !tyUnderruns(s));
    }
    restored(s);
    printf("Accelerated PCM simulation: %d hours of stereo frames at 176400 Hz, all samples matched. No hardware.\n", hours);
}
int main(void) {
    const char *stress=getenv("PHONOCOVE_STRESS_HOURS");
    if (stress && atoi(stress)>0 && atoi(stress)<=24) soak(atoi(stress));
    outputInfoTest(); integerTest();
    const struct statfs mounts[]={
        {.f_mntonname="/mnt/studio",.f_flags=0},
        {.f_mntonname="/mnt/studio/local",.f_flags=MNT_LOCAL}
    };
    assert(networkMount("/mnt/studio/live/song.wav",mounts,2));
    assert(!networkMount("/mnt/studio2/song.wav",mounts,2));
    assert(!networkMount("/mnt/studio/local/song.wav",mounts,2));
    seamTest(); networkTest();
    usbCarrierTest();
    packetTest(176400,false);packetTest(352800,true);packetTest(705600,false);
    reset();hal.transport=kAudioDeviceTransportTypeBuiltIn;rejected(5,"USB-TEST",176400);
    reset();rejected(1,"wrong",176400);
    reset();rejected(4,"USB-TEST",192000);
    reset();hal.formatFlags=12;rejected(4,"USB-TEST",176400);
    reset();hal.owner=123456;rejected(2,"USB-TEST",176400);
    reset();hal.running=1;rejected(2,"USB-TEST",176400);
    reset();hal.gain=.8f;rejected(6,"USB-TEST",176400);
    reset();hal.muted=1;rejected(6,"USB-TEST",176400);
    reset();hal.failedClient=true;
    TYAudio *s=tyCreate();
    assert(tyOpenDoP(s,10,"USB-TEST",176400)==4);restored(s);
    reset();s=configure(176400);hal.failedListener=true;
    assert(tyBegin(s)==4);restored(s);
    reset();s=configure(176400);hal.failStart=true;
    assert(tyBegin(s)==3);restored(s);
    reset();s=configure(352800);hal.separateRate=true;
    assert(tyBegin(s)==0);restored(s);
    reset();s=configure(176400);assert(tyBegin(s)==0);
    dopChanged(10,0,NULL,NULL);renderFrames(2,2);
    assert(!output[0]&&!output[3]&&tyHealth(s)==4);restored(s);
    reset();s=configure(176400);assert(tyBegin(s)==0);
    renderFrames(2,1);assert(!output[0]&&!output[3]&&tyHealth(s)==4);restored(s);
    reset();s=configure(176400);assert(tyBegin(s)==0);
    hal.gain=0.9f;assert(tyHealth(s)==6);
    renderFrames(2,2);assert(!output[0]&&!output[3]);restored(s);
    reset();s=configure(176400);assert(tyBegin(s)==0);
    hal.client.mFormatFlags=9;
    TYOutputInfo info=tyReadOutput(s);
    assert(!info.carrierVerified && info.virtualFormat.floating && !info.physical.floating);
    assert(tyHealth(s)==4);restored(s);
    puts("DoP HAL simulation passed for USB carrier selection (RU7, DX5 II, generic), DSD64/128/256, packed 32 and high-aligned 24, idle and error paths, PCM/DoP gapless seams and revoked tails, bounded network rings and underrun stop.");
}
