// Offline HAL regression tests. Include the patched source, never the installed plug-in.
// Assertions execute HAL and pthread calls, including in release builds.
#undef NDEBUG
#include <assert.h>
#include <string.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdatomic.h>

// Force a reader restart before PushPCM publishes, and session restarts inside a ReadInput copy.
static _Thread_local bool restartDuringWrite;
static _Thread_local unsigned sessionRestartsDuringCopy;
static void* copyWithRestart(void* destination, const void* source, size_t size);
static void* memsetChecked(void* destination, int value, size_t size);
static bool casWithRestart(_Atomic uint64_t* object, uint64_t* expected, uint64_t desired);
#undef memcpy
#define memcpy copyWithRestart
#undef memset
#define memset memsetChecked
#include <mach/mach_time.h>
static uint64_t testHostTime;
#define mach_absolute_time() testHostTime
#undef atomic_compare_exchange_strong
#define atomic_compare_exchange_strong(obj, exp, des) casWithRestart((_Atomic uint64_t*)(obj), (uint64_t*)(exp), (uint64_t)(des))
#include "BlackHole.c"
#undef atomic_compare_exchange_strong
#undef mach_absolute_time
#undef memcpy
#undef memset

static AudioServerPlugInDriverRef driver;
static _Thread_local Float32 outSamples[512 * kNumber_Of_Channels];
static _Thread_local UInt8 inPCMPacket[sizeof(uint64_t) + 512 * sizeof(int16_t)];
static _Atomic uint64_t nextTestToken = 1;
static uint64_t activeTestToken = 0;
static pid_t activeTestPID = 1001;

static void start(AudioObjectID device) {
    assert(BlackHole_StartIO(driver, device, 1) == noErr);
}

static void stop(AudioObjectID device) {
    assert(BlackHole_StopIO(driver, device, 1) == noErr);
}

static OSStatus sessionControlStatus(uint32_t command, uint64_t token, pid_t pid) {
    AudioObjectPropertyAddress addr = {
        kBuddyMicProperty_SessionControl,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    BuddyMicSessionControlPacket pkt = { command, 0, token };
    CFDataRef data = CFDataCreate(NULL, (const UInt8*)&pkt, (CFIndex)sizeof(pkt));
    assert(data != NULL);
    CFPropertyListRef plist = data;
    OSStatus status = BlackHole_SetPropertyData(driver, kObjectID_Device, pid, &addr, 0, NULL, sizeof(plist), &plist);
    CFRelease(data);
    return status;
}

static void sessionControl(SInt32 command) {
    if (command == kBuddyMicSessionControl_Start) {
        activeTestToken = atomic_fetch_add(&nextTestToken, 1);
    }
    assert(sessionControlStatus((uint32_t)command, activeTestToken, activeTestPID) == noErr);
}

static BuddyMicTelemetryPacket readTelemetry(void) {
    AudioObjectPropertyAddress addr = {
        kBuddyMicProperty_Telemetry,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    CFPropertyListRef plist = NULL;
    UInt32 outSize = 0;
    assert(BlackHole_GetPropertyData(driver, kObjectID_Device, activeTestPID, &addr, 0, NULL, sizeof(plist), &outSize, &plist) == noErr);
    assert(plist != NULL && CFGetTypeID(plist) == CFDataGetTypeID());
    assert(CFDataGetLength((CFDataRef)plist) == (CFIndex)sizeof(BuddyMicTelemetryPacket));
    BuddyMicTelemetryPacket pkt;
    memcpy(&pkt, CFDataGetBytePtr((CFDataRef)plist), sizeof(pkt));
    CFRelease(plist);
    return pkt;
}

// Unique 16-bit non-zero samples preserve exact continuity within each test window.
static int16_t pcmSample(UInt64 frame) {
    SInt32 v = (SInt32)((frame % 32766) + 1);
    return (int16_t)v;
}

static OSStatus sendFramesStatus(UInt64 first, UInt32 count, uint64_t token, pid_t pid) {
    assert(count <= 512);
    memcpy(inPCMPacket, &token, sizeof(token));
    int16_t* pcm = (int16_t*)(inPCMPacket + sizeof(uint64_t));
    for (UInt32 i = 0; i < count; ++i) {
        pcm[i] = pcmSample(first + i);
    }
    CFDataRef data = CFDataCreate(NULL, inPCMPacket, (CFIndex)(sizeof(uint64_t) + count * sizeof(int16_t)));
    assert(data != NULL);
    CFPropertyListRef plist = data;
    AudioObjectPropertyAddress addr = {
        kBuddyMicProperty_PushPCM,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    OSStatus status = BlackHole_SetPropertyData(driver, kObjectID_Device, pid, &addr, 0, NULL, sizeof(plist), &plist);
    CFRelease(data);
    return status;
}

static void sendFrames(UInt64 first, UInt32 count) {
    assert(sendFramesStatus(first, count, activeTestToken, activeTestPID) == noErr);
}

static void* restartSession(void* context) {
    unsigned restarts = *(unsigned*)context;
    for (unsigned i = 0; i < restarts; ++i) {
        sessionControl(kBuddyMicSessionControl_Stop);
        sessionControl(kBuddyMicSessionControl_Start);
        sendFrames(20000 + 320 * i, 320);
    }
    return NULL;
}

static void* copyWithRestart(void* destination, const void* source, size_t size) {
    assert(size > 0);
    if (sessionRestartsDuringCopy) {
        pthread_t thread;
        unsigned restarts = sessionRestartsDuringCopy;
        sessionRestartsDuringCopy = 0;
        assert(pthread_create(&thread, NULL, restartSession, &restarts) == 0);
        assert(pthread_join(thread, NULL) == 0);
    }
    return memcpy(destination, source, size);
}

static bool casWithRestart(_Atomic uint64_t* object, uint64_t* expected, uint64_t desired) {
    if (restartDuringWrite) {
        restartDuringWrite = false;
        stop(kObjectID_Device);
        start(kObjectID_Device);
    }
    return atomic_compare_exchange_strong_explicit(object, expected, desired, memory_order_seq_cst, memory_order_seq_cst);
}

static void* memsetChecked(void* destination, int value, size_t size) {
    assert(size > 0);
    return memset(destination, value, size);
}

static void expectScaledFrames(UInt64 time, UInt64 first, UInt32 valid, UInt32 count, Float32 gain) {
    AudioServerPlugInIOCycleInfo cycle = {0};
    cycle.mInputTime.mSampleTime = time;
    assert(valid <= count && count <= 512);
    memset(outSamples, 0xff, sizeof(outSamples));
    assert(BlackHole_DoIOOperation(driver, kObjectID_Device, kObjectID_Stream_Input, 1,
        kAudioServerPlugInIOOperationReadInput, count, &cycle, outSamples, NULL) == noErr);
    for (UInt32 i = 0; i < count; ++i) {
        Float32 expected = i < valid ? gain * ((Float32)pcmSample(first + i) / 32768.0f) : 0.0f;
        for (UInt32 ch = 0; ch < kNumber_Of_Channels; ++ch) {
            assert(outSamples[i * kNumber_Of_Channels + ch] == expected);
        }
    }
}

static void expectFrames(UInt64 time, UInt64 first, UInt32 valid, UInt32 count) {
    expectScaledFrames(time, first, valid, count, 1.0f);
}

static void testRingWrap(void) {
    start(kObjectID_Device);
    sessionControl(kBuddyMicSessionControl_Start);
    UInt64 t = 0;
    for (; t < 2 * kRing_Buffer_Frame_Size; t += 192) {
        sendFrames(t, 192);
        expectFrames(t, t, 192, 192);
    }
    sessionControl(kBuddyMicSessionControl_Stop);
    for (UInt64 i = 0; i < 3 * kRing_Buffer_Frame_Size; i += 256)
        expectFrames(t + i, 0, 0, 256);
    stop(kObjectID_Device);
}

static void testReaderRestartDuringWrite(void) {
    start(kObjectID_Device);
    sessionControl(kBuddyMicSessionControl_Start);
    sendFrames(0, 128);
    restartDuringWrite = true;
    sendFrames(128, 320);
    assert(!restartDuringWrite);
    expectFrames(0, 0, 0, 320);
    sendFrames(448, 320);
    expectFrames(320, 448, 320, 320);
    sessionControl(kBuddyMicSessionControl_Stop);
    stop(kObjectID_Device);
}

static void testSessionRestartDuringRead(Float64 sampleRate, UInt32 queued, unsigned restarts) {
    start(kObjectID_Device);
    sessionControl(kBuddyMicSessionControl_Start);
    gDevice_SampleRate = sampleRate;
    for (UInt32 t = 0; t < queued; t += 64) sendFrames(t, 64);
    sessionRestartsDuringCopy = restarts;
    const UInt32 limit = 128 + 64 + (UInt32)(sampleRate * 0.04);
    expectFrames(42, queued > limit ? queued - limit : 0, queued < 128 ? queued : 128, 128);
    assert(!sessionRestartsDuringCopy);
    assert(gActiveRing->shortReads == 0 && gActiveRing->droppedFrames == 0 && gActiveRing->lastInputTime == 0);
    expectFrames(170, 20000 + 320 * (restarts - 1), 320, 320);
    gDevice_SampleRate = 16000.0;
    sessionControl(kBuddyMicSessionControl_Stop);
    stop(kObjectID_Device);
}

static void testSlowReader(Float64 sampleRate) {
    start(kObjectID_Device);
    sessionControl(kBuddyMicSessionControl_Start);
    gDevice_SampleRate = sampleRate;
    for (UInt64 t = 0; t < kRing_Buffer_Frame_Size; t += 512)
        sendFrames(t, 512);
    assert(gActiveRing->droppedFrames == 0);
    const UInt64 retained = (UInt64)(sampleRate * 0.04) + 512 + 256;
    expectFrames(0, kRing_Buffer_Frame_Size - retained, 256, 256);
    assert(gActiveRing->droppedFrames == kRing_Buffer_Frame_Size - retained);
    gDevice_SampleRate = 16000.0;
    sessionControl(kBuddyMicSessionControl_Stop);
    stop(kObjectID_Device);
}

static void testOverflowRecovery(bool stopSession) {
    start(kObjectID_Device);
    sessionControl(kBuddyMicSessionControl_Start);
    const UInt64 total = 2 * kRing_Buffer_Frame_Size;
    for (UInt64 t = 0; t < total; t += 512)
        sendFrames(t, 512);
    if (stopSession) sessionControl(kBuddyMicSessionControl_Stop);
    expectFrames(total, 0, 0, 256);
    assert(gActiveRing->droppedFrames == total);
    if (!stopSession) {
        sendFrames(total, 320);
        expectFrames(total + 256, total, 320, 320);
        sessionControl(kBuddyMicSessionControl_Stop);
    }
    expectFrames(total + 576, 0, 0, 256);
    stop(kObjectID_Device);
}

static void testPartialOverflow(void) {
    start(kObjectID_Device);
    sessionControl(kBuddyMicSessionControl_Start);
    const UInt64 end = kRing_Buffer_Frame_Size - 128;
    for (UInt64 t = 0; t < end; t += 512)
        sendFrames(t, end - t < 512 ? (UInt32)(end - t) : 512);
    sendFrames(end, 320);
    expectFrames(end, end, 128, 320);
    assert(gActiveRing->droppedFrames == end + 192);
    sessionControl(kBuddyMicSessionControl_Stop);
    stop(kObjectID_Device);
}

static void testRestartAndFlushWithFullRing(void) {
    start(kObjectID_Device);
    sessionControl(kBuddyMicSessionControl_Start);
    for (UInt64 t = 0; t < kRing_Buffer_Frame_Size; t += 512)
        sendFrames(t, 512);
    sessionControl(kBuddyMicSessionControl_Stop);
    sessionControl(kBuddyMicSessionControl_Start);
    sendFrames(1000, 320);
    sendFrames(1320, 320);
    assert(gActiveRing->droppedFrames == 0);
    expectFrames(0, 1000, 320, 320);
    expectFrames(320, 1320, 320, 320);
    expectFrames(640, 0, 0, 320);

    sendFrames(2000, 320);
    sessionControl(kBuddyMicSessionControl_Flush);
    expectFrames(960, 0, 0, 320);
    sendFrames(3000, 320);
    expectFrames(1280, 3000, 320, 320);
    sessionControl(kBuddyMicSessionControl_Stop);
    stop(kObjectID_Device);
}

static void* producer(void* unused) {
    (void)unused;
    for (UInt64 t = 0; t < 262144; t += 64) {
        while (t >= gActiveRing->consumed + 512) sched_yield();
        sendFrames(t, 64);
    }
    return NULL;
}

static void testConcurrentIO(void) {
    start(kObjectID_Device);
    sessionControl(kBuddyMicSessionControl_Start);
    pthread_t thread;
    assert(pthread_create(&thread, NULL, producer, NULL) == 0);
    for (UInt64 t = 0; t < 262144; t += 128) {
        while (gActiveRing->written < t + 128) sched_yield();
        expectFrames(t, t, 128, 128);
    }
    assert(pthread_join(thread, NULL) == 0);
    assert(gActiveRing->droppedFrames == 0 && gActiveRing->shortReads == 0);
    sessionControl(kBuddyMicSessionControl_Stop);
    stop(kObjectID_Device);
}

struct ConcurrentRestartState {
    _Atomic bool readerReady;
    _Atomic bool stopReader;
    UInt64 framesSeen;
};

static void* concurrentRestartReader(void* context) {
    struct ConcurrentRestartState* state = context;
    AudioServerPlugInIOCycleInfo cycle = {0};
    UInt64 lastVal = 0;
    bool hasLastVal = false;
    UInt64 time = 0;
    state->readerReady = true;
    while (!state->stopReader) {
        cycle.mInputTime.mSampleTime = time;
        time += 128;
        memset(outSamples, 0xff, sizeof(outSamples));
        assert(BlackHole_DoIOOperation(driver, kObjectID_Device, kObjectID_Stream_Input, 1,
            kAudioServerPlugInIOOperationReadInput, 128, &cycle, outSamples, NULL) == noErr);
        bool seenZero = false;
        UInt64 blockPrev = 0;
        bool hasBlockPrev = false;
        for (UInt32 i = 0; i < 128; ++i) {
            Float32 left = outSamples[i * kNumber_Of_Channels];
            Float32 right = outSamples[i * kNumber_Of_Channels + 1];
            assert(left == right);
            if (left == 0.0f) {
                seenZero = true;
                continue;
            }
            assert(!seenZero);
            assert(left > 0.0f);
            UInt64 encoded = (UInt64)(left * 32768.0f);
            assert((Float32)encoded / 32768.0f == left && encoded >= 1);
            if (hasBlockPrev) {
                assert(encoded == blockPrev + 1);
            } else if (hasLastVal) {
                assert(encoded > lastVal);
            }
            blockPrev = encoded;
            hasBlockPrev = true;
            lastVal = encoded;
            hasLastVal = true;
            ++state->framesSeen;
        }
        sched_yield();
    }
    return NULL;
}

static void testConcurrentRestart(void) {
    start(kObjectID_Device);
    struct ConcurrentRestartState state = {0};
    pthread_t thread;
    assert(pthread_create(&thread, NULL, concurrentRestartReader, &state) == 0);
    while (!state.readerReady) sched_yield();
    for (UInt64 epoch = 0; epoch < 64; ++epoch) {
        sessionControl(kBuddyMicSessionControl_Start);
        UInt64 base = epoch * 512;
        for (UInt64 offset = 0; offset < 256; offset += 64) {
            sendFrames(base + offset, 64);
            if ((offset & 128) == 0) sched_yield();
        }
        sessionControl(kBuddyMicSessionControl_Stop);
    }
    state.stopReader = true;
    assert(pthread_join(thread, NULL) == 0);
    assert(state.framesSeen > 0);
    stop(kObjectID_Device);
}

static void expectOperation(AudioObjectID device, UInt32 operation, Boolean expected) {
    Boolean supported = !expected;
    assert(BlackHole_WillDoIOOperation(driver, device, 1, operation, &supported, NULL) == noErr);
    assert(supported == expected);
}

static void testControlLists(void) {
    const AudioObjectPropertyScope scopes[] = {
        kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyScopeInput, kAudioObjectPropertyScopeOutput
    };
    const AudioObjectID controls[] = {
        kObjectID_Volume_Input_Master, kObjectID_Mute_Input_Master, kObjectID_ClockSource
    };
    const UInt32 sizes[] = {3, 2, 0};
    for (unsigned s = 0; s < 3; ++s) {
        AudioObjectPropertyAddress address = {
            kAudioObjectPropertyControlList, scopes[s], kAudioObjectPropertyElementMain
        };
        UInt32 bytes = 0;
        assert(!BlackHole_GetPropertyDataSize(driver, kObjectID_Device, 0, &address, 0, NULL, &bytes));
        assert(bytes == sizes[s] * sizeof(AudioObjectID));
        for (UInt32 limit = 1; limit <= 4; ++limit) {
            AudioObjectID ids[5] = {0};
            assert(!BlackHole_GetPropertyData(driver, kObjectID_Device, 0, &address, 0, NULL,
                limit * sizeof(AudioObjectID), &bytes, ids));
            UInt32 count = minimum(sizes[s], limit);
            assert(bytes == count * sizeof(AudioObjectID) && ids[count] == 0);
            assert(!memcmp(ids, controls, bytes));
        }
    }
}

static void testReaderBoundary(void) {
    start(kObjectID_Device);
    sessionControl(kBuddyMicSessionControl_Start);
    BuddyRing* ring = gActiveRing;
    // StopIO has advanced written by one but has not published consumed yet.
    ring->written = kRing_Buffer_Frame_Size + 1;
    sendFrames(0, 64);
    assert(ring->written == kRing_Buffer_Frame_Size + 1 && !ring->droppedFrames);
    ring->consumed = 2;
    sendFrames(64, 64);
    assert(ring->written == kRing_Buffer_Frame_Size + 2 && ring->droppedFrames == 63);
    sessionControl(kBuddyMicSessionControl_Stop);
    stop(kObjectID_Device);
}

static void testSharedClock(void) {
    mach_timebase_info_data_t tb;
    mach_timebase_info(&tb);
    const Float64 ticks = 1e9 * tb.denom / tb.numer / 16000.;
    gDevice_HostTicksPerFrame = ticks;
    gDevice_AdjustedTicksPerFrame = ticks * 1.01;
    publish_clock_interval();
    start(kObjectID_Device);
    Float64 sample;
    UInt64 host, seed;
    testHostTime += (UInt64)(ticks * 16000 * 3.6);
    assert(!BlackHole_GetZeroTimeStamp(driver, kObjectID_Device, 1, &sample, &host, &seed));
    assert(sample == 3 * kDevice_RingBufferSize);
    const UInt64 first = host;
    gClockSource_Value = 1;
    publish_clock_interval();
    assert(!BlackHole_GetZeroTimeStamp(driver, kObjectID_Device, 1, &sample, &host, &seed));
    assert(host == first && sample == 3 * kDevice_RingBufferSize);
    testHostTime += (UInt64)(ticks * 2 * kDevice_RingBufferSize);
    assert(!BlackHole_GetZeroTimeStamp(driver, kObjectID_Device, 1, &sample, &host, &seed));
    assert(sample == 5 * kDevice_RingBufferSize);
    assert(host == (UInt64)(ticks * kDevice_RingBufferSize * 3 +
                            gDevice_AdjustedTicksPerFrame * kDevice_RingBufferSize * 2));
    gClockSource_Value = 0;
    publish_clock_interval();
    stop(kObjectID_Device);
    start(kObjectID_Device);
    assert(!BlackHole_GetZeroTimeStamp(driver, kObjectID_Device, 1, &sample, &host, &seed));
    assert(sample == 0);
    stop(kObjectID_Device);
}

static void testSessionLifecycleWithoutReader(void) {
    // Pushing with no active session must fail explicitly instead of silently returning noErr.
    assert(sendFramesStatus(0, 320, 999999, activeTestPID) == kAudioHardwareNotRunningError);
    // Session can start/push/stop even when no mic reader is running; unheard frames are tracked.
    sessionControl(kBuddyMicSessionControl_Start);
    assert(gRings != NULL && gInject_SessionActive);
    sendFrames(0, 320);
    assert(gActiveRing->written == 0);
    BuddyMicTelemetryPacket tm = readTelemetry();
    assert(tm.sessionToken == activeTestToken);
    assert(tm.acceptedFrames == 0);
    assert(tm.unheardFrames == 320);
    assert(tm.flags == 1u); // sessionActive=1, readerActive=0
    sessionControl(kBuddyMicSessionControl_Stop);
    assert(gRings == NULL && !gInject_SessionActive);
    assert(sendFramesStatus(0, 320, activeTestToken, activeTestPID) == kAudioHardwareNotRunningError);
}

static void testSessionTokenOwnership(void) {
    start(kObjectID_Device);
    uint64_t staleToken = atomic_fetch_add(&nextTestToken, 1);
    uint64_t newToken = atomic_fetch_add(&nextTestToken, 1);
    activeTestToken = newToken;
    assert(sessionControlStatus(kBuddyMicSessionControl_Start, newToken, activeTestPID) == noErr);
    assert(sendFramesStatus(0, 128, newToken, activeTestPID) == noErr);

    // Late Start with a stale token from the same PID must be rejected without resetting the ring.
    assert(sessionControlStatus(kBuddyMicSessionControl_Start, staleToken, activeTestPID) == kAudioHardwareIllegalOperationError);
    // Stale Stop must be a no-op and leave the active session untouched.
    assert(sessionControlStatus(kBuddyMicSessionControl_Stop, staleToken, activeTestPID) == noErr);
    // Stale Flush and PushPCM must return kAudioHardwareNotRunningError.
    assert(sessionControlStatus(kBuddyMicSessionControl_Flush, staleToken, activeTestPID) == kAudioHardwareNotRunningError);
    assert(sendFramesStatus(500, 64, staleToken, activeTestPID) == kAudioHardwareNotRunningError);
    assert(gInject_SessionActive && gInject_ActiveSessionToken == newToken);

    BuddyMicTelemetryPacket tm = readTelemetry();
    assert(tm.sessionToken == newToken && tm.acceptedFrames == 128 && tm.flags == 3u);
    expectFrames(0, 0, 128, 128);
    tm = readTelemetry();
    assert(tm.consumedFrames == 128);

    // Different PID takeover succeeds cleanly (simulating owner restart after crash).
    pid_t otherPID = activeTestPID + 1;
    uint64_t otherToken = 1;
    assert(sessionControlStatus(kBuddyMicSessionControl_Start, otherToken, otherPID) == noErr);
    assert(sendFramesStatus(200, 64, otherToken, otherPID) == noErr);
    assert(sendFramesStatus(0, 64, newToken, activeTestPID) == kAudioHardwareNotRunningError);
    assert(sessionControlStatus(kBuddyMicSessionControl_Stop, otherToken, otherPID) == noErr);
    // Restore default test PID for subsequent tests.
    activeTestToken = 0;
    stop(kObjectID_Device);
}

static void testSmallTailChunkDoesNotShrinkLatencyLimit(void) {
    start(kObjectID_Device);
    sessionControl(kBuddyMicSessionControl_Start);
    // Queue 960 frames (3 x 320) plus a small 32-frame tail chunk (992 total).
    // With a 160-frame reader at 16 kHz, limit is 160 + 320 + 640 = 1120 frames.
    // Overwriting writeQuantum with 32 would shrink limit to 832 and drop frames.
    sendFrames(0, 320);
    sendFrames(320, 320);
    sendFrames(640, 320);
    sendFrames(960, 32);
    expectFrames(0, 0, 160, 160);
    assert(gActiveRing->droppedFrames == 0);
    sessionControl(kBuddyMicSessionControl_Stop);
    stop(kObjectID_Device);
}

int main(void) {
    driver = gAudioServerPlugInDriverRef;
    assert(gDevice_SampleRate == 16000.0);
    assert(kDevice_SampleRatesSize == 1);
    assert(kDevice_SampleRates[0] == 16000.0);
    expectOperation(kObjectID_Device, kAudioServerPlugInIOOperationReadInput, true);
    expectOperation(kObjectID_Device, kAudioServerPlugInIOOperationWriteMix, false);
    testControlLists();
    testSharedClock();
    testSessionLifecycleWithoutReader();
    testSessionTokenOwnership();
    testSmallTailChunkDoesNotShrinkLatencyLimit();
    testReaderBoundary();
    testReaderRestartDuringWrite();
    testSessionRestartDuringRead(16000.0, kRing_Buffer_Frame_Size, 1);
    testSessionRestartDuringRead(16000.0, kRing_Buffer_Frame_Size - 128, 1);
    testSessionRestartDuringRead(16000.0, 64, 1);
    testSessionRestartDuringRead(16000.0, kRing_Buffer_Frame_Size, 3);
    testSessionRestartDuringRead(48000.0, kRing_Buffer_Frame_Size, 1);
    testSessionRestartDuringRead(48000.0, kRing_Buffer_Frame_Size - 128, 1);
    testSessionRestartDuringRead(48000.0, 64, 1);
    testSessionRestartDuringRead(48000.0, kRing_Buffer_Frame_Size, 3);
    testSlowReader(16000.0);
    testSlowReader(48000.0);
    testOverflowRecovery(false);
    testOverflowRecovery(true);
    testPartialOverflow();
    testRestartAndFlushWithFullRing();
    testConcurrentIO();
    testConcurrentRestart();
    testRingWrap();

    start(kObjectID_Device);
    sessionControl(kBuddyMicSessionControl_Start);
    sendFrames(0, 192);
    start(kObjectID_Device);
    stop(kObjectID_Device); // An additional reader must not stop the stream.
    expectFrames(0, 0, 192, 256); // Only the missing suffix is silent.
    sendFrames(192, 320);
    expectFrames(256, 192, 128, 128);
    sessionControl(kBuddyMicSessionControl_Stop);
    expectFrames(384, 320, 192, 256); // Drain the real tail once.
    expectFrames(640, 0, 0, 256);

    sessionControl(kBuddyMicSessionControl_Start);
    sendFrames(1000, 320);
    stop(kObjectID_Device);
    sendFrames(1320, 320);
    start(kObjectID_Device);
    expectFrames(0, 0, 0, 320); // No audio captured before the reader joined.
    gMute_Master_Value = true;
    sendFrames(1640, 320);
    expectFrames(320, 0, 0, 320);
    gMute_Master_Value = false;
    expectFrames(640, 0, 0, 320);
    gVolume_Master_Value = 0.5f;
    sendFrames(1960, 192);
    expectScaledFrames(960, 1960, 192, 256, 0.5f);
    gVolume_Master_Value = 1.0f;
    sendFrames(2152, 64);
    expectFrames(1216, 2152, 64, 64);
    sessionControl(kBuddyMicSessionControl_Stop);
    stop(kObjectID_Device);
    return 0;
}
