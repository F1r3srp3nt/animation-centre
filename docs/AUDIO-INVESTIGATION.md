# Audio investigation — AirPods Max switching between iPhone and Mac

**Question:** does HCG Animation Center make AirPods Max switch from the iPhone to the Mac (interrupting iPhone music)
while it plays a video wallpaper that needs no sound?

**Status:** code fixed and verified on macOS virtual machines. **The switching itself has not been observed or
measured on your Mac yet** — no Mac was connected to the build session. Run the test below and the results file it
writes is the observed evidence.

## 1. What the code did (inspected, 0.1.0)

| Where | Finding |
|---|---|
| `PackPlayerView.buildPlayer` (desktop, editor preview, Maker demo) | `AVPlayerItem(asset: AVURLAsset(url:))` — the file's **audio track stayed enabled**. Silence came only from `isMuted = true` and `volume = 0`. |
| `MediaImporter` (MP4/MOV) | Copied the file unchanged, **keeping its audio track**. (GIF imports never had audio. The bundled sample has no audio track.) |
| Now Playing / remote commands | No `MediaPlayer` framework, no `MPNowPlayingInfoCenter`, no `MPRemoteCommandCenter`, no `AVPlayerView` (which publishes Now Playing by default). Playback uses `AVPlayerLayer` only. |
| Microphone / audio engine | No `AVAudioEngine`, `AVAudioSession`, `AVCapture*`, `AVAudioRecorder`; no microphone usage key. |
| AirPlay | `allowsExternalPlayback` was left at its default (true). |
| Release | Players were released on stop/change, but nothing measured it. |

**Assumption (not yet measured on your Mac):** an `AVPlayer` with an *enabled* audio track keeps an audio render path
running even when muted, i.e. the app runs audio **output I/O** on the default output device. If that device is the
AirPods Max, macOS's automatic switching can treat it as the Mac playing audio and take the headphones from the iPhone.
The sample clip has no audio track, so this could only happen with clips that have one (most real recordings do).

## 2. What changed (0.2.0)

| Change | Effect |
|---|---|
| **Video-only composition** (`SilentVideo.asset(for:)`): the player gets an `AVMutableComposition` containing *only* the clip's video track, same times and orientation | No audio track exists in what is played, so nothing is decoded or rendered to an audio device. Muting stays as a second guard. Looping (`AVQueuePlayer` + `AVPlayerLooper` over the trim range), play-once, speed, trim and scaling are unchanged. |
| **Import keeps the video track only** (passthrough re-mux, no re-encode) — same rule as the iOS importer | New packs carry no audio at all, for every renderer and platform. |
| `allowsExternalPlayback = false`, `preventsDisplaySleepDuringVideoPlayback = false` | Never AirPlays; never keeps the display awake. |
| Live-player accounting (`PackPlayerView.livePlayerCount`, weak) | Tests prove players are gone after changing wallpaper, stopping and repeated apply/stop. |
| `AudioActivity` (Core Audio per-process objects, macOS 14.2+, read-only) | Measures whether a process runs audio output/input. Used by the self-test and by `hcg-audio-probe`. |
| Screen saver module uses the same renderer | Also video-only; releases its player on stop and on `com.apple.screensaver.willstop`. |
| Future audio | Not supported. Would need an explicit opt-in (new format key + user setting) and must not reuse the background path. |

Unchanged and still true: no MediaPlayer / Now Playing / remote commands / AVPlayerView, no microphone, no audio
engine or session. CI fails if any of those symbols or frameworks appear in the app, the probe or the screen saver.

## 3. Verified on macOS virtual machines (CI, simulated environment)

See `VERIFICATION.md` for the run. The self-test measures this process with Core Audio while playing a 6-second clip
**that has an AAC sound track** (`Resources/SelfTest/tone-test.mp4`):

| Check | How |
|---|---|
| App running with no wallpaper: no audio output or input | 2 s of samples |
| Import keeps the video track only | source has 1 audio track → imported file has 0 |
| Control: a muted `AVPlayer` with the sound track enabled (what 0.1.0 did) | recorded whether audio output ran — depends on the VM having an output device |
| Renderer on the same clip: playing, time advancing, **0 audio tracks in the item, no audio output/input** | 3 s of samples |
| Desktop wallpaper from that clip: no audio I/O; switching wallpaper and stopping leave **0 live players** | 3 s + counts |
| No audio I/O after stopping; 20 apply/stop cycles leave 0 players | |
| Screen saver module in a host process: plays, 0 audio tracks, player released after stop; `hcg-audio-probe` sees no I/O from it | |

Results at the tested commit `ffd2abd` (VM audio device: "Apple Virtual Sound Device"): **control — muted player
with the sound track enabled ran audio output: true; renderer on the same clip — output false, input false, 0 audio
tracks;** app idle, desktop wallpaper, after stop and the screen saver — no audio I/O; 0 players left after stop,
wallpaper change and 20 apply/stop cycles; screen saver player released 0.25 s after it stopped.

These run on GitHub's macOS VMs (no Bluetooth, no AirPods; the audio device is virtual). They prove the app
does not run audio I/O; they do **not** prove what your AirPods did.

## 4. Test on your Mac (observed results)

You need: the Mac, the iPhone and the AirPods Max with automatic switching on (*Connect to This Mac: Automatically*),
music playing on the iPhone through the AirPods. From the unzipped download:

```bash
./airpods-switch-test.sh --app "/Applications/HCG Animation Center.app" --probe ./hcg-audio-probe --minutes 5
```

Add `--use-my-wallpaper` to play your own clip (the last one you applied) in phase C instead of the sample. Your own
clip is the realistic case if it was imported by 0.1.0 with a sound track; 0.2.0 plays it video-only anyway.

| Phase | State | Records |
|---|---|---|
| A | app fully quit — the script checks no HCG process is left | your switch count · which processes ran audio I/O |
| B | app running, no wallpaper | same |
| C | app running a silent desktop wallpaper | same + whether *HCG Animation Center* itself ran audio output/input |

It writes `~/Desktop/hcg-airpods-test-<time>/results.md` with your counts (observed), the probe logs (observed),
`audioaccessoryd`/`bluetoothd` system log excerpts (raw, not interpreted), and the HCG / screen-saver processes after
each phase and after quitting (leftover helpers).

How to read it: if switches happen in C but not A/B and the probe shows HCG with OUTPUT, the app is the cause (it
should not, after this fix). If switches happen in A too, or the probe shows another process with OUTPUT when they
happen, something else on the Mac is the cause.

## 5. Observed results

| Phase | Switches (you) | HCG audio I/O (probe) | Other processes with audio I/O | Leftover processes |
|---|---|---|---|---|
| A — app quit | not yet run | — | — | — |
| B — no wallpaper | not yet run | — | — | — |
| C — silent wallpaper | not yet run | — | — | — |

## Helper processes

HCG Animation Center starts no helper or background process of its own. It runs `screencapture` only during
`--self-test`, and `codesign` once when installing the screen saver. The screen saver runs inside macOS's own
`legacyScreenSaver` host. Apple's host process can stay alive after the screen saver stops; the module releases its
player when stopped, so a lingering host holds no decoder or audio. The test script lists these processes.
