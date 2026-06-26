# SpokenAudioFix

A **Theos tweak** for **YouTube on iOS** that makes **Apple Maps turn-by-turn
prompts pause the video's audio instead of ducking it** — so you stop missing a
second of dialogue under every navigation prompt. Works on a **jailbroken**
device (`.deb`) or **sideloaded** with no jailbreak (inject the dylib into a
decrypted YouTube `.ipa`).

## The problem

iOS decides whether a navigation prompt **ducks** (lowers volume) or **pauses**
other audio based on the *other app's* `AVAudioSession` **mode**:

- When Apple Maps speaks a prompt it activates with
  `interruptSpokenAudioAndMixWithOthers`.
- That option **interrupts (pauses)** sessions whose mode is
  `AVAudioSessionModeSpokenAudio`, but only **ducks** everything else.

YouTube configures its playback session with `AVAudioSessionModeDefault`, so even
with **Settings → Maps → Spoken Audio → "Pause Spoken Audio"** enabled, YouTube
gets ducked and you lose audio under the prompt. There is no iOS setting to
"pause everything" — the pause path keys entirely off the other app's mode.

## The fix

While the session category is `Playback`, force the mode to
`AVAudioSessionModeSpokenAudio`. Maps then **pauses** YouTube on a prompt, and
YouTube resumes itself when the prompt ends (it already honors `shouldResume`).

### The subtle part

YouTube does **not** use the common `setCategory:mode:options:error:`. It
configures playback through the 5-argument

```
setCategory:mode:routeSharingPolicy:options:error:
```

Hooking only the usual setters does nothing — the playback session slips past
untouched. `SpokenAudioFix` hooks **every** `AVAudioSession` category/mode
setter, including that 5-arg variant (verified via `idevicesyslog` — see below).

Implementation is a **Theos / Logos tweak** (`%hook`). It targets only the
YouTube bundle (`com.google.ios.youtube`) via `SpokenAudioFix.plist` and links
the Logos hooking runtime (CydiaSubstrate) like every other YouTube `.ipa`
tweak — sideload tools (Feather/Sideloadly) bundle that shim automatically, and
on a jailbroken device the `.deb` pulls it in as a dependency.

## Optional: rewind after a prompt (the "recap" feature)

Like podcast apps that jump back a few seconds when an interruption ends,
SpokenAudioFix can **rewind the video a few seconds when YouTube resumes** after
a Maps prompt, so you re-hear what got cut. **Off by default.**

It adds a native **"SpokenAudioFix" section to YouTube's own Settings menu**:

- a switch — **Rewind after navigation prompt**
- a row — **Rewind amount** → opens a slider (0–20s, snaps to 0.5s) with a live
  readout, pushed onto YouTube's own settings nav stack.

How it works:
- The settings section is injected the way mainstream tweaks do it — adding a
  category id to YouTube's settings order, then building the rows in
  `-[YTSettingsSectionItemManager updateSectionForCategory:withEntry:]`
  (see `SAFSettings.xm`). Two ordering paths are hooked because YouTube ships
  two settings layouts: the classic
  `+[YTAppSettingsPresentationData settingsCategoryOrder]` and the newer
  grouped-settings `-[YTSettingsGroupData orderedCategories]` (recent builds use
  the latter and no longer call the former). In the grouped layout the row is
  placed inside the **Video and audio preferences** group, matched by reading
  YouTube's own localized group title so it works in any language. Private
  YouTube classes are reached via minimal forward declarations, so there's no
  YouTubeHeader build dependency; if a class/selector is missing on a given
  build that path is simply skipped.
- The section icon is a self-contained template SF Symbol (no bundled asset, so
  it works sideloaded too). `YTIIcon` has no custom-image slot, but YouTube's
  settings cell just sends `-iconImageWithColor:` to whatever object is passed
  as the icon, so a small `YTIIcon` subclass returns our image and lets YouTube
  tint it to match the theme.
- On interruption-ended, if enabled, it seeks the active player back N seconds
  via `-[YTPlayerViewController seekToTime:]` (fallback `scrubToTime:`), reading
  the current position from `currentVideoMediaTime` (see `SAFRewind.xm`).
  The active player is captured from
  `playbackController:didActivateVideo:withPlaybackData:`, with a
  window-hierarchy walk as fallback.
- Settings persist in `NSUserDefaults` (`SAF_rewindEnabled`, `SAF_rewindSeconds`).

## Build

Requires [Theos](https://theos.dev). Then:

```bash
make package              # release  -> packages/*.deb
make package DEBUG=1      # with NSLog tracing (tag "SAFIX")
make package FINALPACKAGE=1   # stripped release build
```

Builds for **rootless** jailbreaks by default; override with
`make package THEOS_PACKAGE_SCHEME=rootful`. The compiled dylib lands at
`.theos/obj/SpokenAudioFix.dylib` (used directly for sideloading, below).

Or push to GitHub and let
[`.github/workflows/build.yml`](.github/workflows/build.yml) build the `.deb` on
a macOS runner — download it from the run's **Artifacts**.

## Install — jailbroken

Install the `.deb` from `packages/` with your package manager (Sileo/Zebra) or
`dpkg -i`. It depends on `mobilesubstrate`, drops into
`…/MobileSubstrate/DynamicLibraries`, and the bundle filter loads it only into
YouTube. Respring.

## Install — sideload (no jailbreak)

1. Obtain a **decrypted** YouTube `.ipa` (App Store binaries are FairPlay
   encrypted and can't be re-signed). This repo does **not** ship one.
2. Inject the dylib:
   ```bash
   pip install lief
   python3 inject.py YouTube.ipa .theos/obj/SpokenAudioFix.dylib -o YouTube-SpokenAudioFix.ipa
   ```
   (Feather and Sideloadly can also inject the dylib at sign time instead of
   using `inject.py`.)
3. **Sign + install** the output with **Feather** / **Sideloadly** using your
   own certificate. Because the tweak uses Logos hooks, make sure the signer
   **bundles a Substrate replacement** (CydiaSubstrate / ElleKit) — Feather and
   Sideloadly do this automatically for tweak dylibs.
4. Keep the bundle id `com.google.ios.youtube` and **delete the App Store
   YouTube** first (renaming the bundle id tends to break Google sign-in).

> Free Apple ID certs expire after 7 days — re-sign in Feather when that
> happens. A paid developer cert lasts a year.

## Verify it's working

- **On-device:** play a video, then trigger an Apple Maps turn-by-turn prompt.
  YouTube should **pause** for the prompt and resume afterward (previously it
  kept playing at a ducked volume).
- **With a computer:** build with `make package DEBUG=1`, then:
  ```bash
  idevicesyslog | grep --line-buffered SAFIX
  ```
  Play a video and trigger a Maps prompt. The smoking gun is a
  `SAFIX INTERRUPTION` line when the prompt fires — ducking produces no
  interruption, so an interruption notification means iOS is now *pausing*
  YouTube. You should also see
  `effective-after=AVAudioSessionModeSpokenAudio` on the Playback config line.

## How it was reverse-engineered

`idevicesyslog` with a debug build showed YouTube's real playback call:

```
SAFIX setCategory:mode:routeSharingPolicy:options: cat=…Playback mode=…Default rsp=1 opt=0 force=1
SAFIX PLAYBACK … forced=…SpokenAudio  effective-after=…SpokenAudio
SAFIX INTERRUPTION …          <- Maps prompt now pauses instead of ducks
```

That `INTERRUPTION` line appearing where there used to be silent ducking is the
proof the fix works.

## Notes / caveats

- Per-app, jailed: only affects the YouTube process it's injected into.
- Music videos now pause (not duck) under prompts too — usually what you want,
  but it's all-or-nothing per session.
- Each YouTube update means re-inject + re-sign; the hook surface is stable
  Apple API so it should keep working across app updates.
- Not affiliated with Google or Apple. For personal use on your own device.
