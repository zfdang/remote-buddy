// Offline HAL regression tests. Include the patched source, never the installed plug-in.
// Assertions execute HAL and pthread calls, including in release builds.
#undef NDEBUG
#include <assert.h>
#include <string.h>
#include <stdbool.h>

// Force a reader restart inside a WriteMix copy without timing-dependent sleeps.
static _Thread_local bool restartDuringCopy;
static _Thread_local unsigned sinkRestartsDuringCopy;
static void* copyWithRestart(void* destination, const void* source, size_t size);
static void* memsetChecked(void* destination, int value, size_t size);
#undef memcpy
#define memcpy copyWithRestart
#undef memset
#define memset memsetChecked
#include <mach/mach_time.h>
static uint64_t testHostTime;
#define mach_absolute_time() testHostTime
#include "BlackHole.c"
#undef mach_absolute_time
#undef memcpy
#undef memset

static AudioServerPlugInDriverRef driver;
static _Thread_local Float32 samples[512 * kNumber_Of_Channels];

static void start(AudioObjectID device) {
    assert(BlackHole_StartIO(driver, device, 1) == noErr);
}

static void stop(AudioObjectID device) {
    assert(BlackHole_StopIO(driver, device, 1) == noErr);
}

static void sendFrames(UInt64 time, UInt64 first, UInt32 count);

static void* restartSink(void* context) {
    unsigned restarts = *(unsigned*)context;
    for (unsigned i = 0; i < restarts; ++i) {
        stop(kObjectID_Device2);
        start(kObjectID_Device2);
        sendFrames(0, 80000 + 320 * i, 320);
    }
    return NULL;
}

static void* copyWithRestart(void* destination, const void* source, size_t size) {
    assert(size > 0);
    if (sinkRestartsDuringCopy) {
        pthread_t thread;
        unsigned restarts = sinkRestartsDuringCopy;
        sinkRestartsDuringCopy = 0;
        assert(pthread_create(&thread, NULL, restartSink, &restarts) == 0);
        assert(pthread_join(thread, NULL) == 0);
    }
    if (restartDuringCopy) {
        restartDuringCopy = false;
        stop(kObjectID_Device);
        start(kObjectID_Device);
    }
    return memcpy(destination, source, size);
}

static void* memsetChecked(void* destination, int value, size_t size) {
    assert(size > 0);
    return memset(destination, value, size);
}

// Unique, exactly representable stereo samples reveal repeats, gaps and channel swaps.
static Float32 sample(UInt64 frame, UInt32 channel) {
    return (channel ? -1 : 1) * (Float32)(frame + 1) / 1048576;
}

static void sendFrames(UInt64 time, UInt64 first, UInt32 count) {
    AudioServerPlugInIOCycleInfo cycle = {0};
    cycle.mOutputTime.mSampleTime = time;
    assert(count <= 512);
    for (UInt32 i = 0; i < count; ++i) {
        for (UInt32 ch = 0; ch < kNumber_Of_Channels; ++ch)
            samples[i * kNumber_Of_Channels + ch] = sample(first + i, ch);
    }
    assert(BlackHole_DoIOOperation(driver, kObjectID_Device2, kObjectID_Stream_Output, 1,
        kAudioServerPlugInIOOperationWriteMix, count, &cycle, samples, NULL) == noErr);
}

static void expectScaledFrames(UInt64 time, UInt64 first, UInt32 valid, UInt32 count, Float32 gain) {
    AudioServerPlugInIOCycleInfo cycle = {0};
    cycle.mInputTime.mSampleTime = time;
    assert(valid <= count && count <= 512);
    memset(samples, 0xff, sizeof(samples));
    assert(BlackHole_DoIOOperation(driver, kObjectID_Device, kObjectID_Stream_Input, 1,
        kAudioServerPlugInIOOperationReadInput, count, &cycle, samples, NULL) == noErr);
    for (UInt32 i = 0; i < count; ++i) {
        for (UInt32 ch = 0; ch < kNumber_Of_Channels; ++ch) {
            Float32 expected = i < valid ? gain * sample(first + i, ch) : 0;
            assert(samples[i * kNumber_Of_Channels + ch] == expected);
        }
    }
}

static void expectFrames(UInt64 time, UInt64 first, UInt32 valid, UInt32 count) {
    expectScaledFrames(time, first, valid, count, 1.0f);
}

static void testClockOffset(UInt64 offset) {
    start(kObjectID_Device);
    start(kObjectID_Device2);
    UInt64 t = 0;
    // Cross the ring boundary in the middle of a block.
    for (; t < 2 * kRing_Buffer_Frame_Size; t += 192) {
        sendFrames(t + offset, t, 192);
        expectFrames(t, t, 192, 192);
    }
    stop(kObjectID_Device2);
    for (UInt64 i = 0; i < 3 * kRing_Buffer_Frame_Size; i += 256)
        expectFrames(t + i, 0, 0, 256);
    stop(kObjectID_Device);
}

static void testReaderRestartDuringWrite(void) {
    start(kObjectID_Device);
    start(kObjectID_Device2);
    sendFrames(0, 0, 128);
    restartDuringCopy = true;
    sendFrames(128, 128, 320);
    assert(!restartDuringCopy);
    expectFrames(0, 0, 0, 320);
    sendFrames(448, 448, 320);
    expectFrames(320, 448, 320, 320);
    stop(kObjectID_Device2);
    stop(kObjectID_Device);
}

static void testSinkRestartDuringRead(Float64 sampleRate, UInt32 queued, unsigned restarts) {
    start(kObjectID_Device);
    start(kObjectID_Device2);
    gDevice_SampleRate = sampleRate;
    // End with a known 64-frame quantum to make backlog trimming predictable.
    for (UInt32 t = 0; t < queued; t += 64) sendFrames(t, t, 64);
    sinkRestartsDuringCopy = restarts;
    const UInt32 limit = 128 + 64 + (UInt32)(sampleRate * 0.04);
    expectFrames(42, queued > limit ? queued - limit : 0, queued < 128 ? queued : 128, 128);
    assert(!sinkRestartsDuringCopy);
    assert(gActiveRing->shortReads == 0 && gActiveRing->droppedFrames == 0 && gActiveRing->lastInputTime == 0);
    expectFrames(170, 80000 + 320 * (restarts - 1), 320, 320);
    gDevice_SampleRate = 48000.0;
    stop(kObjectID_Device2);
    stop(kObjectID_Device);
}

static void testSlowReader(Float64 sampleRate) {
    start(kObjectID_Device);
    start(kObjectID_Device2);
    gDevice_SampleRate = sampleRate;
    // Before overflow, keep 40 ms plus both IO quanta.
    for (UInt64 t = 0; t < kRing_Buffer_Frame_Size; t += 512)
        sendFrames(t, t, 512);
    assert(gActiveRing->droppedFrames == 0);
    const UInt64 retained = (UInt64)(sampleRate * 0.04) + 512 + 256;
    expectFrames(0, kRing_Buffer_Frame_Size - retained, 256, 256);
    assert(gActiveRing->droppedFrames == kRing_Buffer_Frame_Size - retained);
    gDevice_SampleRate = 48000.0;
    stop(kObjectID_Device2);
    stop(kObjectID_Device);
}

static void testOverflowRecovery(bool stopSink) {
    start(kObjectID_Device);
    start(kObjectID_Device2);
    const UInt64 total = 2 * kRing_Buffer_Frame_Size;
    for (UInt64 t = 0; t < total; t += 512)
        sendFrames(t, t, 512);
    if (stopSink) stop(kObjectID_Device2);
    // The last accepted frames are now more than four seconds old at 16 kHz.
    expectFrames(total, 0, 0, 256);
    assert(gActiveRing->droppedFrames == total);
    if (!stopSink) {
        sendFrames(total, total, 320);
        expectFrames(total + 256, total, 320, 320);
        stop(kObjectID_Device2);
    }
    expectFrames(total + 576, 0, 0, 256);
    stop(kObjectID_Device);
}

static void testPartialOverflow(void) {
    start(kObjectID_Device);
    start(kObjectID_Device2);
    const UInt64 end = kRing_Buffer_Frame_Size - 128;
    for (UInt64 t = 0; t < end; t += 512)
        sendFrames(t, t, end - t < 512 ? (UInt32)(end - t) : 512);
    sendFrames(end, end, 320);
    expectFrames(end, end, 128, 320);
    assert(gActiveRing->droppedFrames == end + 192);
    stop(kObjectID_Device2);
    stop(kObjectID_Device);
}

static void testRestartWithFullRing(void) {
    start(kObjectID_Device);
    start(kObjectID_Device2);
    for (UInt64 t = 0; t < kRing_Buffer_Frame_Size; t += 512)
        sendFrames(t, t, 512);
    stop(kObjectID_Device2);
    start(kObjectID_Device2);
    // The mic has not made a single read since the previous sink stopped.
    sendFrames(0, 70000, 320);
    sendFrames(320, 70320, 320);
    assert(gActiveRing->droppedFrames == 0);
    expectFrames(0, 70000, 320, 320);
    expectFrames(320, 70320, 320, 320);
    expectFrames(640, 0, 0, 320);
    stop(kObjectID_Device2);
    stop(kObjectID_Device);
}

static void* producer(void* unused) {
    for (UInt64 t = 0; t < 262144; t += 64) {
        while (t >= gActiveRing->consumed + 512) sched_yield();
        sendFrames(123 + t, t, 64);
    }
    return NULL;
}

static void testConcurrentIO(void) {
    start(kObjectID_Device);
    start(kObjectID_Device2);
    pthread_t thread;
    assert(pthread_create(&thread, NULL, producer, NULL) == 0);
    for (UInt64 t = 0; t < 262144; t += 128) {
        while (gActiveRing->written < t + 128) sched_yield();
        expectFrames(t, t, 128, 128);
    }
    assert(pthread_join(thread, NULL) == 0);
    assert(gActiveRing->droppedFrames == 0 && gActiveRing->shortReads == 0);
    stop(kObjectID_Device2);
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
    UInt64 lastFrame = 0;
    bool hasLastFrame = false;
    UInt64 time = 0;
    state->readerReady = true;
    while (!state->stopReader) {
        cycle.mInputTime.mSampleTime = time;
        time += 128;
        memset(samples, 0xff, sizeof(samples));
        assert(BlackHole_DoIOOperation(driver, kObjectID_Device, kObjectID_Stream_Input, 1,
            kAudioServerPlugInIOOperationReadInput, 128, &cycle, samples, NULL) == noErr);
        bool seenZero = false;
        UInt64 blockPrev = 0;
        bool hasBlockPrev = false;
        for (UInt32 i = 0; i < 128; ++i) {
            Float32 left = samples[i * kNumber_Of_Channels];
            Float32 right = samples[i * kNumber_Of_Channels + 1];
            if (left == 0.0f && right == 0.0f) {
                seenZero = true;
                continue;
            }
            assert(!seenZero);
            assert(left > 0.0f && right == -left);
            Float32 scaled = left * 1048576.0f;
            UInt64 encoded = (UInt64)scaled;
            assert((Float32)encoded == scaled && encoded >= 1);
            UInt64 frame = encoded - 1;
            if (hasBlockPrev) {
                assert(frame == blockPrev + 1);
                assert(frame / 4096 == blockPrev / 4096);
            } else if (hasLastFrame) {
                assert(frame > lastFrame);
            }
            blockPrev = frame;
            hasBlockPrev = true;
            lastFrame = frame;
            hasLastFrame = true;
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
        start(kObjectID_Device2);
        UInt64 base = epoch * 4096;
        for (UInt64 offset = 0; offset < 512; offset += 64) {
            sendFrames(base + offset, base + offset, 64);
            if ((offset & 128) == 0) sched_yield();
        }
        stop(kObjectID_Device2);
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
    const AudioObjectID controls[][3] = {
        {kObjectID_Volume_Input_Master, kObjectID_Mute_Input_Master, kObjectID_ClockSource},
        {kObjectID_Volume_Output_Master, kObjectID_Mute_Output_Master}
    };
    const UInt32 sizes[][3] = {{3, 2, 0}, {2, 0, 2}};
    for (unsigned d = 0; d < 2; ++d) {
        AudioObjectID device = d ? kObjectID_Device2 : kObjectID_Device;
        for (unsigned s = 0; s < 3; ++s) {
            AudioObjectPropertyAddress address = {
                kAudioObjectPropertyControlList, scopes[s], kAudioObjectPropertyElementMain
            };
            UInt32 bytes = 0;
            assert(!BlackHole_GetPropertyDataSize(driver, device, 0, &address, 0, NULL, &bytes));
            assert(bytes == sizes[d][s] * sizeof(AudioObjectID));
            for (UInt32 limit = 1; limit <= 4; ++limit) {
                AudioObjectID ids[5] = {0};
                assert(!BlackHole_GetPropertyData(driver, device, 0, &address, 0, NULL,
                    limit * sizeof(AudioObjectID), &bytes, ids));
                UInt32 count = minimum(sizes[d][s], limit);
                assert(bytes == count * sizeof(AudioObjectID) && ids[count] == 0);
                assert(!memcmp(ids, controls[d], bytes));
            }
        }
    }
}

static void testReaderBoundary(void) {
    start(kObjectID_Device);
    start(kObjectID_Device2);
    BuddyRing* ring = gActiveRing;
    // StopIO has advanced written by one but has not published consumed yet.
    ring->written = kRing_Buffer_Frame_Size + 1;
    sendFrames(0, 0, 64);
    assert(ring->written == kRing_Buffer_Frame_Size + 1 && !ring->droppedFrames);
    ring->consumed = 2;
    sendFrames(64, 64, 64);
    assert(ring->written == kRing_Buffer_Frame_Size + 2 && ring->droppedFrames == 63);
    stop(kObjectID_Device);
    stop(kObjectID_Device2);
}

static void testSharedClock(void) {
    mach_timebase_info_data_t tb;
    mach_timebase_info(&tb);
    const Float64 ticks = 1e9 * tb.denom / tb.numer / 48000.;
    gDevice_HostTicksPerFrame = ticks;
    gDevice_AdjustedTicksPerFrame = ticks * 1.01;
    publish_clock_interval();
    start(kObjectID_Device);
    start(kObjectID_Device2);
    Float64 sample;
    UInt64 host, seed;
    testHostTime += (UInt64)(ticks * 48000 * 1.2);
    assert(!BlackHole_GetZeroTimeStamp(driver, kObjectID_Device, 1, &sample, &host, &seed));
    assert(sample == 3 * kDevice_RingBufferSize);
    const UInt64 first = host;
    gClockSource_Value = 1;
    publish_clock_interval();
    assert(!BlackHole_GetZeroTimeStamp(driver, kObjectID_Device2, 1, &sample, &host, &seed));
    assert(host == first && sample == 3 * kDevice_RingBufferSize);
    testHostTime += (UInt64)(ticks * 2 * kDevice_RingBufferSize);
    assert(!BlackHole_GetZeroTimeStamp(driver, kObjectID_Device, 1, &sample, &host, &seed));
    assert(sample == 5 * kDevice_RingBufferSize);
    assert(host == (UInt64)(ticks * kDevice_RingBufferSize * 3 +
                            gDevice_AdjustedTicksPerFrame * kDevice_RingBufferSize * 2));
    gClockSource_Value = 0;
    publish_clock_interval();
    stop(kObjectID_Device2);
    stop(kObjectID_Device);
    start(kObjectID_Device);
    assert(!BlackHole_GetZeroTimeStamp(driver, kObjectID_Device, 1, &sample, &host, &seed));
    assert(sample == 0);
    stop(kObjectID_Device);
}

int main(void) {
    driver = gAudioServerPlugInDriverRef;
    assert(gDevice_SampleRate == 48000.0);
    assert(kDevice_SampleRatesSize == 1);
    assert(kDevice_SampleRates[0] == 48000.0);
    expectOperation(kObjectID_Device, kAudioServerPlugInIOOperationReadInput, true);
    expectOperation(kObjectID_Device, kAudioServerPlugInIOOperationWriteMix, false);
    expectOperation(kObjectID_Device2, kAudioServerPlugInIOOperationReadInput, false);
    expectOperation(kObjectID_Device2, kAudioServerPlugInIOOperationWriteMix, true);
    testControlLists();
    testSharedClock();
    testReaderBoundary();
    testReaderRestartDuringWrite();
    testSinkRestartDuringRead(16000.0, kRing_Buffer_Frame_Size, 1);
    testSinkRestartDuringRead(16000.0, kRing_Buffer_Frame_Size - 128, 1);
    testSinkRestartDuringRead(16000.0, 64, 1);
    testSinkRestartDuringRead(16000.0, kRing_Buffer_Frame_Size, 3);
    testSinkRestartDuringRead(48000.0, kRing_Buffer_Frame_Size, 1);
    testSinkRestartDuringRead(48000.0, kRing_Buffer_Frame_Size - 128, 1);
    testSinkRestartDuringRead(48000.0, 64, 1);
    testSinkRestartDuringRead(48000.0, kRing_Buffer_Frame_Size, 3);
    testSlowReader(16000.0);
    testSlowReader(48000.0);
    testOverflowRecovery(false);
    testOverflowRecovery(true);
    testPartialOverflow();
    testRestartWithFullRing();
    testConcurrentIO();
    testConcurrentRestart();
    testClockOffset(0);
    testClockOffset(2 * kRing_Buffer_Frame_Size);
    testClockOffset(387);
    start(kObjectID_Device);
    start(kObjectID_Device2);
    sendFrames(0, 0, 192);
    start(kObjectID_Device2);
    start(kObjectID_Device);
    stop(kObjectID_Device);
    stop(kObjectID_Device2); // An additional client must not reset the stream.
    expectFrames(0, 0, 192, 256); // Only the missing suffix is silent.
    sendFrames(192, 192, 320);
    expectFrames(256, 192, 128, 128);
    stop(kObjectID_Device2);
    expectFrames(384, 320, 192, 256); // Drain the real tail once.
    expectFrames(640, 0, 0, 256);

    start(kObjectID_Device2);
    sendFrames(0, 0, 320);
    stop(kObjectID_Device2);
    start(kObjectID_Device2);
    sendFrames(0, 1000, 320);
    expectFrames(896, 1000, 320, 320); // No previous writer's tail.
    stop(kObjectID_Device);
    sendFrames(320, 1320, 320);
    start(kObjectID_Device);
    expectFrames(0, 0, 0, 320); // No audio captured before the reader joined.
    gMute_Master_Value = true;
    sendFrames(640, 1640, 320);
    expectFrames(320, 0, 0, 320);
    gMute_Master_Value = false;
    expectFrames(640, 0, 0, 320);
    gVolume_Master_Value = 0.5f;
    sendFrames(960, 1960, 192);
    expectScaledFrames(960, 1960, 192, 256, 0.5f);
    gVolume_Master_Value = 1.0f;
    sendFrames(1152, 2152, 64);
    expectFrames(1216, 2152, 64, 64);
    stop(kObjectID_Device);
    stop(kObjectID_Device2);
    return 0;
}
