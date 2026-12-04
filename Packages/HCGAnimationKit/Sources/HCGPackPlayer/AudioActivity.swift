//
//  AudioActivity.swift
//  HCGPackPlayer — Hakmi Capital Group
//
//  Measures audio-device activity per process with Core Audio's process objects (macOS 14.2+):
//  kAudioProcessPropertyIsRunningOutput / IsRunningInput say whether a process currently runs audio I/O on any device.
//  This is the activity that can make macOS route audio (and Bluetooth headphones such as AirPods Max) to the Mac.
//
//  Read-only: it never opens an audio device, never starts I/O and never asks for the microphone.
//

#if os(macOS)
import CoreAudio
import Foundation

public enum AudioActivity {
    public struct ProcessIO: Equatable, Sendable, CustomStringConvertible {
        public var pid: pid_t
        public var bundleID: String
        public var output: Bool
        public var input: Bool
        public var description: String {
            "\(bundleID.isEmpty ? "pid \(pid)" : bundleID) [\(pid)]\(output ? " OUTPUT" : "")\(input ? " INPUT" : "")"
        }
    }

    /// Whether this macOS has per-process audio objects (14.2 or later).
    public static var isSupported: Bool {
        if #available(macOS 14.2, *) { return true }
        return false
    }

    /// Audio I/O of one process, or nil if Core Audio has no object for it (it never touched audio) or the API is
    /// unavailable.
    public static func io(pid: pid_t) -> ProcessIO? {
        guard #available(macOS 14.2, *) else { return nil }
        var objectID = AudioObjectID(kAudioObjectUnknown)
        var pidValue = pid
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                                                UInt32(MemoryLayout<pid_t>.size), &pidValue, &size, &objectID)
        guard status == noErr, objectID != kAudioObjectUnknown else { return nil }
        return read(objectID)
    }

    /// Every process Core Audio knows about.
    public static func allProcesses() -> [ProcessIO] {
        guard #available(macOS 14.2, *) else { return [] }
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr,
              size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap(read)
    }

    @available(macOS 14.2, *)
    private static func read(_ id: AudioObjectID) -> ProcessIO? {
        func bool(_ selector: AudioObjectPropertySelector) -> Bool {
            var a = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                               mElement: kAudioObjectPropertyElementMain)
            var v: UInt32 = 0
            var s = UInt32(MemoryLayout<UInt32>.size)
            return AudioObjectGetPropertyData(id, &a, 0, nil, &s, &v) == noErr && v != 0
        }
        var a = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyPID, mScope: kAudioObjectPropertyScopeGlobal,
                                           mElement: kAudioObjectPropertyElementMain)
        var pid: pid_t = -1
        var s = UInt32(MemoryLayout<pid_t>.size)
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &s, &pid) == noErr else { return nil }
        var bundle = ""
        a.mSelector = kAudioProcessPropertyBundleID
        var cf: Unmanaged<CFString>?
        s = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        if AudioObjectGetPropertyData(id, &a, 0, nil, &s, &cf) == noErr, let cf { bundle = cf.takeRetainedValue() as String }
        return ProcessIO(pid: pid, bundleID: bundle, output: bool(kAudioProcessPropertyIsRunningOutput),
                         input: bool(kAudioProcessPropertyIsRunningInput))
    }

    /// The default output device's name and whether any process is running I/O on it.
    public static func defaultOutput() -> (name: String, runningSomewhere: Bool)? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != kAudioObjectUnknown else { return nil }
        address.mSelector = kAudioObjectPropertyName
        var cf: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var name = "?"
        if AudioObjectGetPropertyData(device, &address, 0, nil, &size, &cf) == noErr, let cf { name = cf.takeRetainedValue() as String }
        address.mSelector = kAudioDevicePropertyDeviceIsRunningSomewhere
        var running: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        _ = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &running)
        return (name, running != 0)
    }

    /// Samples this process for `seconds` and reports whether it ever ran audio output or input.
    public static func sampleSelf(seconds: Double, interval: Double = 0.1) async -> (supported: Bool, sawOutput: Bool, sawInput: Bool, samples: Int) {
        guard isSupported else { return (false, false, false, 0) }
        let pid = ProcessInfo.processInfo.processIdentifier
        var out = false, inp = false, n = 0
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if let io = io(pid: pid) { out = out || io.output; inp = inp || io.input }
            n += 1
            try? await Task.sleep(nanoseconds: UInt64(interval * 1e9))
        }
        return (true, out, inp, n)
    }
}
#endif
