#!/usr/bin/env python3
"""Verify driver identity and exercise split-device audio IO without installing the plug-in."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parent.parent
source = root / '.build/buddy-driver/BlackHole/BlackHole/BlackHole.c'
if not source.is_file():
    raise SystemExit('Run scripts/build-driver.sh first.')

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
int main(void) {
    CFStringRef box_uid = get_box_uid();
    CFStringRef device_uid = get_device_uid();
    CFStringRef device2_uid = get_device2_uid();
    expect(CFRetain(box_uid), CFSTR("BuddyMic2ch_UID"));
    expect(CFRetain(device_uid), CFSTR("BuddyMic2ch_UID"));
    expect(CFRetain(device2_uid), CFSTR("BuddyMic2ch_2_UID"));
    expect(get_device_model_uid(), CFSTR("BuddyMic2ch_ModelUID"));
    expect_uid_translation(kAudioPlugInPropertyTranslateUIDToBox, box_uid, kObjectID_Box);
    expect_uid_translation(kAudioPlugInPropertyTranslateUIDToBox, CFSTR("unknown"), kAudioObjectUnknown);
    expect_uid_translation(kAudioPlugInPropertyTranslateUIDToDevice, device_uid, kObjectID_Device);
    expect_uid_translation(kAudioPlugInPropertyTranslateUIDToDevice, device2_uid, kObjectID_Device2);
    expect_uid_translation(kAudioPlugInPropertyTranslateUIDToDevice, CFSTR("unknown"), kAudioObjectUnknown);
    CFRelease(box_uid);
    CFRelease(device_uid);
    CFRelease(device2_uid);
    expect_owner(kObjectID_Stream_Input, kObjectID_Device);
    expect_owner(kObjectID_Volume_Input_Master, kObjectID_Device);
    expect_owner(kObjectID_Mute_Input_Master, kObjectID_Device);
#if kHas_Driver_Name_Format
    expect(get_device_name(), CFSTR("BuddyMic 2ch"));
    expect(get_device2_name(), CFSTR("BuddyMic 2ch 2"));
    expect_owner(kObjectID_Stream_Output, kObjectID_Device);
    expect_owner(kObjectID_Volume_Output_Master, kObjectID_Device);
    expect_owner(kObjectID_Mute_Output_Master, kObjectID_Device);
#else
    expect(get_device_name(), CFSTR("Remote Buddy Mic"));
    expect(get_device2_name(), CFSTR("Remote Buddy Mic Output"));
    assert(kDevice_IsHidden == false);
    assert(kDevice2_IsHidden == true);
    assert(kDevice_HasInput == true);
    assert(kDevice_HasOutput == false);
    assert(kDevice2_HasInput == false);
    assert(kDevice2_HasOutput == true);
    assert(device_stream_list_size(kAudioObjectPropertyScopeInput, kObjectID_Device) == 1);
    assert(device_stream_list_size(kAudioObjectPropertyScopeOutput, kObjectID_Device) == 0);
    assert(device_stream_list_size(kAudioObjectPropertyScopeInput, kObjectID_Device2) == 0);
    assert(device_stream_list_size(kAudioObjectPropertyScopeOutput, kObjectID_Device2) == 1);
    expect_owner(kObjectID_Stream_Output, kObjectID_Device2);
    expect_owner(kObjectID_Volume_Output_Master, kObjectID_Device2);
    expect_owner(kObjectID_Mute_Output_Master, kObjectID_Device2);
#endif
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
                '-DkDevice2_Name="Remote Buddy Mic Output"',
                '-DkDevice_HasInput=true',
                '-DkDevice_HasOutput=false',
                '-DkDevice2_HasInput=false',
                '-DkDevice2_HasOutput=true',
                '-DkDevice2_IsHidden=true',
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
print('Driver naming, unidirectional stream and audio continuity checks passed.')
