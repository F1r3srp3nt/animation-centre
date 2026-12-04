//
//  hcg-audio-probe — which processes are running audio I/O, second by second (Hakmi Capital Group)
//
//    hcg-audio-probe [--seconds 300] [--interval 1] [--log probe.log]
//
//  Read-only: uses Core Audio's per-process objects (macOS 14.2+). It never opens an audio device or the microphone.
//  Prints the default output device, whether anything runs on it, and every change in which processes run audio
//  output/input. Used by scripts/airpods-switch-test.sh.
//

import Foundation
#if os(macOS)
import HCGPackPlayer

var seconds = 300.0, interval = 1.0
var logURL: URL?
var args = CommandLine.arguments.dropFirst().makeIterator()
while let a = args.next() {
    switch a {
    case "--seconds": seconds = Double(args.next() ?? "") ?? seconds
    case "--interval": interval = Double(args.next() ?? "") ?? interval
    case "--log": logURL = args.next().map { URL(fileURLWithPath: $0) }
    default: print("usage: hcg-audio-probe [--seconds N] [--interval S] [--log file]"); exit(2)
    }
}
guard AudioActivity.isSupported else { print("hcg-audio-probe needs macOS 14.2 or later"); exit(1) }
let formatter = ISO8601DateFormatter()
var handle: FileHandle?
if let logURL {
    FileManager.default.createFile(atPath: logURL.path, contents: nil)
    handle = try? FileHandle(forWritingTo: logURL)
}
func emit(_ line: String) {
    let l = "\(formatter.string(from: Date()))  \(line)"
    print(l)
    fflush(stdout)
    handle?.write(Data((l + "\n").utf8))
}
var last: [String] = ["<start>"]
var lastDevice = ""
let end = Date().addingTimeInterval(seconds)
emit("probe start: \(Int(seconds)) s every \(interval) s")
while Date() < end {
    let active = AudioActivity.allProcesses().filter { $0.output || $0.input }.map(\.description).sorted()
    if let d = AudioActivity.defaultOutput() {
        let dev = "default output: \(d.name), running: \(d.runningSomewhere)"
        if dev != lastDevice { emit(dev); lastDevice = dev }
    }
    if active != last {
        emit(active.isEmpty ? "audio I/O: none" : "audio I/O: " + active.joined(separator: "; "))
        last = active
    }
    Thread.sleep(forTimeInterval: interval)
}
emit("probe end")
#else
print("hcg-audio-probe runs on macOS only")
#endif
