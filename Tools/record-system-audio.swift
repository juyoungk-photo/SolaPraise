//
//  record-system-audio.swift — what the Mac is playing, to a file
//  SolaPraise — developer tool, not part of the app target.
//
//  Records the Mac's own output through a Core Audio process tap
//  (macOS 14.2+) — a reference recording playing in a browser, the app
//  in the simulator — so the chord detector can be judged on real music
//  rather than on synthesized chords (Tools/bench-chord-audio.swift).
//
//  The tap is macOS-only: AudioHardwareCreateProcessTap is unavailable on
//  iOS, and so to the iPad app running on a Mac. That is why this is a
//  tool and not a feature.
//
//  The tapped audio is muted on the speakers while it records (CATapMuted),
//  so a recording can run without filling the room. The first run asks for
//  「시스템 오디오 녹음」 permission for the app that runs it (Terminal, or
//  Claude); without it the file is silence, which this tool reports.
//
//  Build and run:
//      xcrun swiftc -O -sdk "$(xcrun --show-sdk-path --sdk macosx)" \
//        Tools/record-system-audio.swift -o /tmp/record-system-audio
//      /tmp/record-system-audio out.wav 240 [--bundle com.apple.Safari] [--audible]
//
//  Recordings of other people's music stay out of the repository.
//

import AVFoundation
import CoreAudio
import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
    exit(1)
}

/// `--list`: which apps are playing now, by bundle id — what `--bundle` takes.
func listPlaying() {
    var address = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyProcessObjectList,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size)
    var processes = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &processes)
    for process in processes {
        var running: UInt32 = 0
        var runningSize = UInt32(MemoryLayout<UInt32>.size)
        address.mSelector = kAudioProcessPropertyIsRunningOutput
        AudioObjectGetPropertyData(process, &address, 0, nil, &runningSize, &running)
        address.mSelector = kAudioProcessPropertyBundleID
        var bundle: Unmanaged<CFString>?
        var bundleSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        AudioObjectGetPropertyData(process, &address, 0, nil, &bundleSize, &bundle)
        let id = (bundle?.takeRetainedValue() as String?) ?? "?"
        print("\(running != 0 ? "▶︎" : " ") \(id)")
    }
}

var arguments = Array(CommandLine.arguments.dropFirst())
if arguments.first == "--list" { listPlaying(); exit(0) }
let audible = arguments.contains("--audible")
arguments.removeAll { $0 == "--audible" }
var bundles: [String] = []
while let index = arguments.firstIndex(of: "--bundle"), index + 1 < arguments.count {
    bundles.append(arguments[index + 1])
    arguments.removeSubrange(index...(index + 1))
}
guard arguments.count >= 1 else {
    fail("usage: record-system-audio <out.wav> [seconds=30] [--bundle <id>]… [--audible]")
}
let outURL = URL(fileURLWithPath: arguments[0])
let seconds = arguments.count > 1 ? Double(arguments[1]) ?? 30 : 30

// MARK: - The tap

let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
if !bundles.isEmpty {
    // Only these apps: a notification sound or another tab stays out.
    if #available(macOS 26.0, *) {
        description.bundleIDs = bundles
        description.isExclusive = false
    } else {
        fail("--bundle needs macOS 26")
    }
}
description.uuid = UUID()
description.name = "SolaPraise bench"
description.isPrivate = true
description.muteBehavior = audible ? .unmuted : .muted

var tapID = AudioObjectID(kAudioObjectUnknown)
var status = AudioHardwareCreateProcessTap(description, &tapID)
guard status == noErr else { fail("탭을 만들 수 없습니다 (\(status))") }
defer { AudioHardwareDestroyProcessTap(tapID) }

var formatAddress = AudioObjectPropertyAddress(
    mSelector: kAudioTapPropertyFormat,
    mScope: kAudioObjectPropertyScopeGlobal,
    mElement: kAudioObjectPropertyElementMain)
var streamFormat = AudioStreamBasicDescription()
var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
status = AudioObjectGetPropertyData(tapID, &formatAddress, 0, nil, &size, &streamFormat)
guard status == noErr, let tapFormat = AVAudioFormat(streamDescription: &streamFormat) else {
    fail("탭 형식을 읽을 수 없습니다 (\(status))")
}

// MARK: - An aggregate device that carries it

func defaultOutputUID() -> String {
    var address = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultSystemOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)
    var device = AudioObjectID(kAudioObjectUnknown)
    var size = UInt32(MemoryLayout<AudioObjectID>.size)
    AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
    address.mSelector = kAudioDevicePropertyDeviceUID
    var uid: Unmanaged<CFString>?
    size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    AudioObjectGetPropertyData(device, &address, 0, nil, &size, &uid)
    return (uid?.takeRetainedValue() as String?) ?? ""
}

let outputUID = defaultOutputUID()
let aggregate: [String: Any] = [
    kAudioAggregateDeviceNameKey: "SolaPraise bench",
    kAudioAggregateDeviceUIDKey: UUID().uuidString,
    kAudioAggregateDeviceMainSubDeviceKey: outputUID,
    kAudioAggregateDeviceIsPrivateKey: true,
    kAudioAggregateDeviceIsStackedKey: false,
    kAudioAggregateDeviceTapAutoStartKey: true,
    kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
    kAudioAggregateDeviceTapListKey: [[
        kAudioSubTapDriftCompensationKey: true,
        kAudioSubTapUIDKey: description.uuid.uuidString,
    ]],
]
var deviceID = AudioObjectID(kAudioObjectUnknown)
status = AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &deviceID)
guard status == noErr else { fail("집합 기기를 만들 수 없습니다 (\(status))") }
defer { AudioHardwareDestroyAggregateDevice(deviceID) }

// MARK: - Writing

let file: AVAudioFile
do {
    file = try AVAudioFile(forWriting: outURL, settings: tapFormat.settings,
                           commonFormat: .pcmFormatFloat32, interleaved: tapFormat.isInterleaved)
} catch {
    fail("파일을 만들 수 없습니다: \(error.localizedDescription)")
}

let queue = DispatchQueue(label: "record-system-audio")
let lock = NSLock()
var framesWritten: AVAudioFramePosition = 0
var peak: Float = 0

var procID: AudioDeviceIOProcID?
status = AudioDeviceCreateIOProcIDWithBlock(&procID, deviceID, queue) { _, input, _, _, _ in
    guard let buffer = AVAudioPCMBuffer(pcmFormat: tapFormat, bufferListNoCopy: input,
                                        deallocator: nil) else { return }
    try? file.write(from: buffer)
    var local: Float = 0
    for audioBuffer in UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)) {
        guard let data = audioBuffer.mData else { continue }
        let samples = data.assumingMemoryBound(to: Float.self)
        for i in 0 ..< Int(audioBuffer.mDataByteSize) / MemoryLayout<Float>.size {
            local = max(local, abs(samples[i]))
        }
    }
    lock.lock()
    framesWritten += AVAudioFramePosition(buffer.frameLength)
    peak = max(peak, local)
    lock.unlock()
}
guard status == noErr, let procID else { fail("입력을 열 수 없습니다 (\(status))") }
defer { AudioDeviceDestroyIOProcID(deviceID, procID) }

status = AudioDeviceStart(deviceID, procID)
guard status == noErr else { fail("녹음을 시작할 수 없습니다 (\(status))") }

print("녹음 중 \(Int(seconds))초 → \(outURL.path)  (\(Int(tapFormat.sampleRate)) Hz, \(tapFormat.channelCount)ch\(audible ? "" : ", 스피커 음소거"))")
let started = Date()
while Date().timeIntervalSince(started) < seconds {
    Thread.sleep(forTimeInterval: 1)
}
AudioDeviceStop(deviceID, procID)
// The header's sizes are written on close; a script that just ends
// leaves a file that reads as empty.
queue.sync {}
file.close()

lock.lock()
let frames = framesWritten, loudest = peak
lock.unlock()
let recorded = Double(frames) / tapFormat.sampleRate
print(String(format: "%.1f초 녹음, 최대 %.3f", recorded, loudest))
if loudest == 0 {
    fail("소리가 없습니다 — 아무것도 재생 중이 아니었거나, 시스템 오디오 녹음 권한이 없습니다 (시스템 설정 › 개인정보 보호 및 보안 › 화면 및 시스템 오디오 녹음).")
}
