#!/usr/bin/env python3
"""Verify driver identity and exercise split-device audio IO without installing the plug-in."""
from pathlib import Path
import re
import subprocess
import tempfile

root = Path(__file__).resolve().parent.parent
source = root / '.build/buddy-driver/BlackHole/BlackHole/BlackHole.c'
if not source.is_file():
    raise SystemExit('Run scripts/build-driver.sh first.')

build_driver = (root / 'scripts/build-driver.sh').read_text()
build_package = (root / 'scripts/build-driver-package.sh').read_text()
assert '-DkSampleRates=16000' in build_driver, 'build-driver.sh must pin -DkSampleRates=16000'
driver_version_match = re.search(r'CFBundleShortVersionString\s+([0-9]+\.[0-9]+\.[0-9]+)', build_driver)
package_version_match = re.search(r'--version\s+([0-9]+\.[0-9]+\.[0-9]+)', build_package)
assert driver_version_match and package_version_match and driver_version_match.group(1) == package_version_match.group(1), (
    'Driver bundle version and installer package version must match'
)

with tempfile.TemporaryDirectory(prefix='buddy-driver-identity-') as directory:
    work = Path(directory)
    # Include the real source so its private getters are exercised, rather than copied.
    harness = work / 'identity.c'
    harness.write_text('''#include <assert.h>
#include "BlackHole.c"
static void expect(CFStringRef actual, CFStringRef expected) {
    assert(actual != NULL);
    assert(CFEqual(actual, expected));
    CFRelease(actual);
}
static void expect_owner(AudioObjectID object_id, AudioObjectID expected_owner) {
    AudioObjectPropertyAddress addr = {
        kAudioObjectPropertyOwner,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    AudioObjectID actual_owner = kAudioObjectUnknown;
    UInt32 out_size = 0;
    OSStatus status = BlackHole_GetPropertyData(
        gAudioServerPlugInDriverRef,
        object_id,
        0,
        &addr,
        0,
        NULL,
        sizeof(actual_owner),
        &out_size,
        &actual_owner
    );
    assert(status == kAudioHardwareNoError);
    assert(out_size == sizeof(AudioObjectID));
    assert(actual_owner == expected_owner);
}
static void expect_uid_translation(AudioObjectPropertySelector selector, CFStringRef uid, AudioObjectID expected_object) {
    AudioObjectPropertyAddress addr = {
        selector,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    AudioObjectID actual_object = 0xFFFFFFFFu;
    UInt32 out_size = 0;
    OSStatus status = BlackHole_GetPropertyData(
        gAudioServerPlugInDriverRef,
        kObjectID_PlugIn,
        0,
        &addr,
        sizeof(CFStringRef),
        &uid,
        sizeof(actual_object),
        &out_size,
        &actual_object
    );
    assert(status == kAudioHardwareNoError);
    assert(out_size == sizeof(AudioObjectID));
    assert(actual_object == expected_object);

    UInt32 bad_qualifier = 0;
    status = BlackHole_GetPropertyData(
        gAudioServerPlugInDriverRef,
        kObjectID_PlugIn,
        0,
        &addr,
        sizeof(bad_qualifier),
        &bad_qualifier,
        sizeof(actual_object),
        &out_size,
        &actual_object
    );
    assert(status == kAudioHardwareBadPropertySizeError);
}
#if !kHas_Driver_Name_Format
static void expect_fixed_device_sample_rate(AudioObjectID device_id) {
    AudioObjectPropertyAddress rate_addr = {
        kAudioDevicePropertyNominalSampleRate,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    Float64 rate = 0;
    UInt32 out_size = 0;
    OSStatus status = BlackHole_GetPropertyData(
        gAudioServerPlugInDriverRef,
        device_id,
        0,
        &rate_addr,
        0,
        NULL,
        sizeof(rate),
        &out_size,
        &rate
    );
    assert(status == kAudioHardwareNoError);
    assert(out_size == sizeof(Float64));
    assert(rate == 16000.0);

    AudioObjectPropertyAddress avail_addr = {
        kAudioDevicePropertyAvailableNominalSampleRates,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    UInt32 avail_size = 0;
    status = BlackHole_GetPropertyDataSize(
        gAudioServerPlugInDriverRef,
        device_id,
        0,
        &avail_addr,
        0,
        NULL,
        &avail_size
    );
    assert(status == kAudioHardwareNoError);
    assert(avail_size == sizeof(AudioValueRange));

    AudioValueRange ranges[2] = {{0, 0}, {0, 0}};
    status = BlackHole_GetPropertyData(
        gAudioServerPlugInDriverRef,
        device_id,
        0,
        &avail_addr,
        0,
        NULL,
        sizeof(ranges),
        &out_size,
        ranges
    );
    assert(status == kAudioHardwareNoError);
    assert(out_size == sizeof(AudioValueRange));
    assert(ranges[0].mMinimum == 16000.0 && ranges[0].mMaximum == 16000.0);

    Float64 rejected_rates[] = { 44100.0, 48000.0 };
    for (size_t i = 0; i < sizeof(rejected_rates) / sizeof(rejected_rates[0]); ++i) {
        Float64 bad_rate = rejected_rates[i];
        status = BlackHole_SetPropertyData(
            gAudioServerPlugInDriverRef,
            device_id,
            0,
            &rate_addr,
            0,
            NULL,
            sizeof(bad_rate),
            &bad_rate
        );
        assert(status == kAudioHardwareIllegalOperationError);
    }

    Float64 valid_rate = 16000.0;
    status = BlackHole_SetPropertyData(
        gAudioServerPlugInDriverRef,
        device_id,
        0,
        &rate_addr,
        0,
        NULL,
        sizeof(valid_rate),
        &valid_rate
    );
    assert(status == kAudioHardwareNoError);

    rate = 0;
    status = BlackHole_GetPropertyData(
        gAudioServerPlugInDriverRef,
        device_id,
        0,
        &rate_addr,
        0,
        NULL,
        sizeof(rate),
        &out_size,
        &rate
    );
    assert(status == kAudioHardwareNoError);
    assert(rate == 16000.0);
}

static void expect_fixed_stream_sample_rate(AudioObjectID stream_id) {
    AudioObjectPropertySelector format_selectors[] = {
        kAudioStreamPropertyVirtualFormat,
        kAudioStreamPropertyPhysicalFormat
    };
    AudioObjectPropertySelector avail_selectors[] = {
        kAudioStreamPropertyAvailableVirtualFormats,
        kAudioStreamPropertyAvailablePhysicalFormats
    };
    for (size_t s = 0; s < 2; ++s) {
        AudioObjectPropertyAddress fmt_addr = {
            format_selectors[s],
            kAudioObjectPropertyScopeGlobal,
            kAudioObjectPropertyElementMain
        };
        AudioStreamBasicDescription fmt = {0};
        UInt32 out_size = 0;
        OSStatus status = BlackHole_GetPropertyData(
            gAudioServerPlugInDriverRef,
            stream_id,
            0,
            &fmt_addr,
            0,
            NULL,
            sizeof(fmt),
            &out_size,
            &fmt
        );
        assert(status == kAudioHardwareNoError);
        assert(out_size == sizeof(AudioStreamBasicDescription));
        assert(fmt.mSampleRate == 16000.0);

        AudioObjectPropertyAddress avail_addr = {
            avail_selectors[s],
            kAudioObjectPropertyScopeGlobal,
            kAudioObjectPropertyElementMain
        };
        UInt32 avail_size = 0;
        status = BlackHole_GetPropertyDataSize(
            gAudioServerPlugInDriverRef,
            stream_id,
            0,
            &avail_addr,
            0,
            NULL,
            &avail_size
        );
        assert(status == kAudioHardwareNoError);
        assert(avail_size == sizeof(AudioStreamRangedDescription));

        AudioStreamRangedDescription ranged[2] = {0};
        status = BlackHole_GetPropertyData(
            gAudioServerPlugInDriverRef,
            stream_id,
            0,
            &avail_addr,
            0,
            NULL,
            sizeof(ranged),
            &out_size,
            ranged
        );
        assert(status == kAudioHardwareNoError);
        assert(out_size == sizeof(AudioStreamRangedDescription));
        assert(ranged[0].mFormat.mSampleRate == 16000.0);
        assert(ranged[0].mSampleRateRange.mMinimum == 16000.0);
        assert(ranged[0].mSampleRateRange.mMaximum == 16000.0);

        Float64 rejected_rates[] = { 44100.0, 48000.0 };
        for (size_t i = 0; i < sizeof(rejected_rates) / sizeof(rejected_rates[0]); ++i) {
            AudioStreamBasicDescription bad_fmt = fmt;
            bad_fmt.mSampleRate = rejected_rates[i];
            status = BlackHole_SetPropertyData(
                gAudioServerPlugInDriverRef,
                stream_id,
                0,
                &fmt_addr,
                0,
                NULL,
                sizeof(bad_fmt),
                &bad_fmt
            );
            assert(status == kAudioHardwareIllegalOperationError);
        }

        status = BlackHole_SetPropertyData(
            gAudioServerPlugInDriverRef,
            stream_id,
            0,
            &fmt_addr,
            0,
            NULL,
            sizeof(fmt),
            &fmt
        );
        assert(status == kAudioHardwareNoError);

        AudioStreamBasicDescription check_fmt = {0};
        status = BlackHole_GetPropertyData(
            gAudioServerPlugInDriverRef,
            stream_id,
            0,
            &fmt_addr,
            0,
            NULL,
            sizeof(check_fmt),
            &out_size,
            &check_fmt
        );
        assert(status == kAudioHardwareNoError);
        assert(check_fmt.mSampleRate == 16000.0);
    }
}
#endif
static void expect_custom_properties(void) {
    AudioObjectPropertyAddress list_addr = {
        kAudioObjectPropertyCustomPropertyInfoList,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    assert(BlackHole_HasProperty(gAudioServerPlugInDriverRef, kObjectID_Device, 0, &list_addr));
    Boolean settable = true;
    assert(BlackHole_IsPropertySettable(gAudioServerPlugInDriverRef, kObjectID_Device, 0, &list_addr, &settable) == kAudioHardwareNoError);
    assert(!settable);

    UInt32 data_size = 0;
    assert(BlackHole_GetPropertyDataSize(gAudioServerPlugInDriverRef, kObjectID_Device, 0, &list_addr, 0, NULL, &data_size) == kAudioHardwareNoError);
    assert(data_size == 3 * sizeof(AudioServerPlugInCustomPropertyInfo));

    AudioServerPlugInCustomPropertyInfo infos[3] = {0};
    UInt32 out_size = 0;
    assert(BlackHole_GetPropertyData(gAudioServerPlugInDriverRef, kObjectID_Device, 0, &list_addr, 0, NULL, sizeof(infos), &out_size, infos) == kAudioHardwareNoError);
    assert(out_size == sizeof(infos));
    assert(infos[0].mSelector == kBuddyMicProperty_PushPCM);
    assert(infos[0].mPropertyDataType == kAudioServerPlugInCustomPropertyDataTypeCFPropertyList);
    assert(infos[0].mQualifierDataType == kAudioServerPlugInCustomPropertyDataTypeNone);
    assert(infos[1].mSelector == kBuddyMicProperty_SessionControl);
    assert(infos[1].mPropertyDataType == kAudioServerPlugInCustomPropertyDataTypeCFPropertyList);
    assert(infos[1].mQualifierDataType == kAudioServerPlugInCustomPropertyDataTypeNone);
    assert(infos[2].mSelector == kBuddyMicProperty_Telemetry);
    assert(infos[2].mPropertyDataType == kAudioServerPlugInCustomPropertyDataTypeCFPropertyList);
    assert(infos[2].mQualifierDataType == kAudioServerPlugInCustomPropertyDataTypeNone);

    AudioObjectPropertyAddress ctrl_addr = {
        kBuddyMicProperty_SessionControl,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    assert(BlackHole_HasProperty(gAudioServerPlugInDriverRef, kObjectID_Device, 0, &ctrl_addr));
    assert(BlackHole_IsPropertySettable(gAudioServerPlugInDriverRef, kObjectID_Device, 0, &ctrl_addr, &settable) == kAudioHardwareNoError);
    assert(settable);
    CFPropertyListRef version_plist = NULL;
    assert(BlackHole_GetPropertyData(gAudioServerPlugInDriverRef, kObjectID_Device, 0, &ctrl_addr, 0, NULL, sizeof(version_plist), &out_size, &version_plist) == kAudioHardwareNoError);
    assert(out_size == sizeof(CFPropertyListRef));
    assert(version_plist != NULL && CFGetTypeID(version_plist) == CFNumberGetTypeID());
    SInt32 version = 0;
    assert(CFNumberGetValue((CFNumberRef)version_plist, kCFNumberSInt32Type, &version));
    assert(version == kBuddyMicProtocolVersion);
    assert(version == 2);
    CFRelease(version_plist);

    BuddyMicSessionControlPacket bad_pkt = { 99, 0, 1 };
    CFDataRef bad_pkt_data = CFDataCreate(NULL, (const UInt8*)&bad_pkt, sizeof(bad_pkt));
    CFPropertyListRef bad_plist = bad_pkt_data;
    assert(BlackHole_SetPropertyData(gAudioServerPlugInDriverRef, kObjectID_Device, 100, &ctrl_addr, 0, NULL, sizeof(bad_plist), &bad_plist) == kAudioHardwareIllegalOperationError);
    CFRelease(bad_pkt_data);

    BuddyMicSessionControlPacket zero_tok_pkt = { kBuddyMicSessionControl_Start, 0, 0 };
    CFDataRef zero_tok_data = CFDataCreate(NULL, (const UInt8*)&zero_tok_pkt, sizeof(zero_tok_pkt));
    CFPropertyListRef zero_tok_plist = zero_tok_data;
    assert(BlackHole_SetPropertyData(gAudioServerPlugInDriverRef, kObjectID_Device, 100, &ctrl_addr, 0, NULL, sizeof(zero_tok_plist), &zero_tok_plist) == kAudioHardwareIllegalOperationError);
    CFRelease(zero_tok_data);

    BuddyMicSessionControlPacket reserved_pkt = { kBuddyMicSessionControl_Start, 1, 1 };
    CFDataRef reserved_data = CFDataCreate(NULL, (const UInt8*)&reserved_pkt, sizeof(reserved_pkt));
    CFPropertyListRef reserved_plist = reserved_data;
    assert(BlackHole_SetPropertyData(gAudioServerPlugInDriverRef, kObjectID_Device, 100, &ctrl_addr, 0, NULL, sizeof(reserved_plist), &reserved_plist) == kAudioHardwareIllegalOperationError);
    CFRelease(reserved_data);

    CFStringRef wrong_type = CFSTR("invalid");
    CFPropertyListRef wrong_plist = wrong_type;
    assert(BlackHole_SetPropertyData(gAudioServerPlugInDriverRef, kObjectID_Device, 100, &ctrl_addr, 0, NULL, sizeof(wrong_plist), &wrong_plist) == kAudioHardwareIllegalOperationError);

    AudioObjectPropertyAddress pcm_addr = {
        kBuddyMicProperty_PushPCM,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    assert(BlackHole_HasProperty(gAudioServerPlugInDriverRef, kObjectID_Device, 0, &pcm_addr));
    assert(BlackHole_IsPropertySettable(gAudioServerPlugInDriverRef, kObjectID_Device, 0, &pcm_addr, &settable) == kAudioHardwareNoError);
    assert(settable);
    CFPropertyListRef empty_data = NULL;
    assert(BlackHole_GetPropertyData(gAudioServerPlugInDriverRef, kObjectID_Device, 0, &pcm_addr, 0, NULL, sizeof(empty_data), &out_size, &empty_data) == kAudioHardwareNoError);
    assert(empty_data != NULL && CFGetTypeID(empty_data) == CFDataGetTypeID() && CFDataGetLength((CFDataRef)empty_data) == 0);
    CFRelease(empty_data);

    // Reject non-CFData, missing token header, zero token, odd payload length, and oversized buffers.
    assert(BlackHole_SetPropertyData(gAudioServerPlugInDriverRef, kObjectID_Device, 100, &pcm_addr, 0, NULL, sizeof(wrong_plist), &wrong_plist) == kAudioHardwareIllegalOperationError);
    UInt8 short_bytes[4] = {1, 2, 3, 4};
    CFDataRef short_data = CFDataCreate(NULL, short_bytes, sizeof(short_bytes));
    CFPropertyListRef short_plist = short_data;
    assert(BlackHole_SetPropertyData(gAudioServerPlugInDriverRef, kObjectID_Device, 100, &pcm_addr, 0, NULL, sizeof(short_plist), &short_plist) == kAudioHardwareBadPropertySizeError);
    CFRelease(short_data);

    UInt8 zero_pcm_tok[sizeof(uint64_t)] = {0};
    CFDataRef zero_pcm_tok_data = CFDataCreate(NULL, zero_pcm_tok, sizeof(zero_pcm_tok));
    CFPropertyListRef zero_pcm_tok_plist = zero_pcm_tok_data;
    assert(BlackHole_SetPropertyData(gAudioServerPlugInDriverRef, kObjectID_Device, 100, &pcm_addr, 0, NULL, sizeof(zero_pcm_tok_plist), &zero_pcm_tok_plist) == kAudioHardwareIllegalOperationError);
    CFRelease(zero_pcm_tok_data);

    UInt8 odd_bytes[sizeof(uint64_t) + 3] = {1, 0, 0, 0, 0, 0, 0, 0, 1, 2, 3};
    CFDataRef odd_data = CFDataCreate(NULL, odd_bytes, sizeof(odd_bytes));
    CFPropertyListRef odd_plist = odd_data;
    assert(BlackHole_SetPropertyData(gAudioServerPlugInDriverRef, kObjectID_Device, 100, &pcm_addr, 0, NULL, sizeof(odd_plist), &odd_plist) == kAudioHardwareBadPropertySizeError);
    CFRelease(odd_data);

    size_t oversized_bytes = sizeof(uint64_t) + (size_t)(kRing_Buffer_Frame_Size + 1) * sizeof(int16_t);
    UInt8* oversized = calloc(1, oversized_bytes);
    assert(oversized != NULL);
    uint64_t tok = 1;
    memcpy(oversized, &tok, sizeof(tok));
    CFDataRef oversized_data = CFDataCreate(NULL, oversized, (CFIndex)oversized_bytes);
    CFPropertyListRef oversized_plist = oversized_data;
    assert(BlackHole_SetPropertyData(gAudioServerPlugInDriverRef, kObjectID_Device, 100, &pcm_addr, 0, NULL, sizeof(oversized_plist), &oversized_plist) == kAudioHardwareBadPropertySizeError);
    CFRelease(oversized_data);
    free(oversized);

    // Telemetry property must be present and read-only.
    AudioObjectPropertyAddress tm_addr = {
        kBuddyMicProperty_Telemetry,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    assert(BlackHole_HasProperty(gAudioServerPlugInDriverRef, kObjectID_Device, 0, &tm_addr));
    assert(BlackHole_IsPropertySettable(gAudioServerPlugInDriverRef, kObjectID_Device, 0, &tm_addr, &settable) == kAudioHardwareNoError);
    assert(!settable);
    CFPropertyListRef tm_plist = NULL;
    assert(BlackHole_GetPropertyData(gAudioServerPlugInDriverRef, kObjectID_Device, 0, &tm_addr, 0, NULL, sizeof(tm_plist), &out_size, &tm_plist) == kAudioHardwareNoError);
    assert(tm_plist != NULL && CFGetTypeID(tm_plist) == CFDataGetTypeID() && CFDataGetLength((CFDataRef)tm_plist) == (CFIndex)sizeof(BuddyMicTelemetryPacket));
    CFRelease(tm_plist);

    // Wrong scope must be rejected.
    AudioObjectPropertyAddress input_scope_addr = {
        kBuddyMicProperty_PushPCM,
        kAudioObjectPropertyScopeInput,
        kAudioObjectPropertyElementMain
    };
    assert(!BlackHole_HasProperty(gAudioServerPlugInDriverRef, kObjectID_Device, 0, &input_scope_addr));
}

int main(void) {
    CFStringRef box_uid = get_box_uid();
    CFStringRef device_uid = get_device_uid();
    expect(CFRetain(box_uid), CFSTR("BuddyMic2ch_UID"));
    expect(CFRetain(device_uid), CFSTR("BuddyMic2ch_UID"));
    expect(get_device_model_uid(), CFSTR("BuddyMic2ch_ModelUID"));
    expect_uid_translation(kAudioPlugInPropertyTranslateUIDToBox, box_uid, kObjectID_Box);
    expect_uid_translation(kAudioPlugInPropertyTranslateUIDToBox, CFSTR("unknown"), kAudioObjectUnknown);
    expect_uid_translation(kAudioPlugInPropertyTranslateUIDToDevice, device_uid, kObjectID_Device);
    expect_uid_translation(kAudioPlugInPropertyTranslateUIDToDevice, CFSTR("unknown"), kAudioObjectUnknown);
    expect_owner(kObjectID_Stream_Input, kObjectID_Device);
    expect_owner(kObjectID_Volume_Input_Master, kObjectID_Device);
    expect_owner(kObjectID_Mute_Input_Master, kObjectID_Device);
#if kHas_Driver_Name_Format
    CFStringRef device2_uid = get_device2_uid();
    expect(CFRetain(device2_uid), CFSTR("BuddyMic2ch_2_UID"));
    expect_uid_translation(kAudioPlugInPropertyTranslateUIDToDevice, device2_uid, kObjectID_Device2);
    CFRelease(device2_uid);
    expect(get_device_name(), CFSTR("BuddyMic 2ch"));
    expect(get_device2_name(), CFSTR("BuddyMic 2ch 2"));
    expect_owner(kObjectID_Stream_Output, kObjectID_Device);
    expect_owner(kObjectID_Volume_Output_Master, kObjectID_Device);
    expect_owner(kObjectID_Mute_Output_Master, kObjectID_Device);
#else
    expect_uid_translation(kAudioPlugInPropertyTranslateUIDToDevice, CFSTR("BuddyMic2ch_2_UID"), kAudioObjectUnknown);
    expect(get_device_name(), CFSTR("Remote Buddy Mic"));
    assert(kDevice_IsHidden == false);
    assert(kDevice_HasInput == true);
    assert(kDevice_HasOutput == false);
    assert(!kHas_Device2);
    assert(device_stream_list_size(kAudioObjectPropertyScopeInput, kObjectID_Device) == 1);
    assert(device_stream_list_size(kAudioObjectPropertyScopeOutput, kObjectID_Device) == 0);
    AudioObjectPropertyAddress dev_list_addr = {
        kAudioPlugInPropertyDeviceList,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    UInt32 list_size = 0;
    assert(BlackHole_GetPropertyDataSize(gAudioServerPlugInDriverRef, kObjectID_PlugIn, 0, &dev_list_addr, 0, NULL, &list_size) == kAudioHardwareNoError);
    assert(list_size == sizeof(AudioObjectID));
    AudioObjectID dev_ids[2] = {0, 0};
    UInt32 out_size = 0;
    assert(BlackHole_GetPropertyData(gAudioServerPlugInDriverRef, kObjectID_PlugIn, 0, &dev_list_addr, 0, NULL, sizeof(dev_ids), &out_size, dev_ids) == kAudioHardwareNoError);
    assert(out_size == sizeof(AudioObjectID) && dev_ids[0] == kObjectID_Device && dev_ids[1] == 0);
    AudioObjectPropertyAddress box_list_addr = {
        kAudioBoxPropertyDeviceList,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    assert(BlackHole_GetPropertyDataSize(gAudioServerPlugInDriverRef, kObjectID_Box, 0, &box_list_addr, 0, NULL, &list_size) == kAudioHardwareNoError);
    assert(list_size == sizeof(AudioObjectID));
    dev_ids[0] = 0; dev_ids[1] = 0;
    assert(BlackHole_GetPropertyData(gAudioServerPlugInDriverRef, kObjectID_Box, 0, &box_list_addr, 0, NULL, sizeof(dev_ids), &out_size, dev_ids) == kAudioHardwareNoError);
    assert(out_size == sizeof(AudioObjectID) && dev_ids[0] == kObjectID_Device && dev_ids[1] == 0);
    expect_fixed_device_sample_rate(kObjectID_Device);
    expect_fixed_stream_sample_rate(kObjectID_Stream_Input);
    expect_custom_properties();
    assert(!BlackHole_HasProperty(gAudioServerPlugInDriverRef, kObjectID_Device2, 0, &dev_list_addr));
#endif
    CFRelease(box_uid);
    CFRelease(device_uid);
    return 0;
}
''')
    for formatted in (0, 1):
        executable = work / f'identity-{formatted}'
        flags = [f'-DkHas_Driver_Name_Format={formatted}', '-DkNumber_Of_Channels=2']
        if formatted:
            flags += ['-DkDriver_Name="BuddyMic"']
        else:
            flags += [
                '-DkDriver_Name="BuddyMic2ch"',
                '-DkDevice_Name="Remote Buddy Mic"',
                '-DkDevice_HasInput=true',
                '-DkDevice_HasOutput=false',
                '-DkDevice2_HasInput=false',
                '-DkDevice2_HasOutput=false',
                '-DkSampleRates=16000',
                '-DkDefault_SampleRate=16000.0',
            ]
        sources = [harness]
        if not formatted:
            sources.append(root / 'scripts/test-driver-audio.c')
        for test in sources:
            subprocess.run([
                'xcrun', 'clang', '-O2', '-Werror=format-extra-args',
                '-I', str(source.parent), *flags, str(test), '-o', str(executable),
                '-framework', 'CoreFoundation', '-framework', 'CoreAudio',
                '-framework', 'Accelerate',
            ], check=True)
            subprocess.run([str(executable)], check=True, timeout=30)
print('Driver naming, single input-only device, custom property injection and audio continuity checks passed.')
