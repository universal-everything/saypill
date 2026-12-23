# SayPill

**Talk. Your Mac types.** Free dictation for your Mac: hold **Fn**, say it, done. No cloud, no account, and your voice never leaves your computer.

**[Download for Mac](https://github.com/universal-everything/saypill/releases/latest/download/SayPill.dmg)** or see [saypill.universaleverything.io](https://saypill.universaleverything.io).

![A dictated email with SayPill's pill below it](docs/dictation.jpg)

- **Private:** speech becomes text on your Mac. No account, no server, no tracking.
- **Hands-free:** tap Fn twice to keep recording, once to stop.
- **Light on memory:** the speech model is loaded while you talk and leaves memory when it isn't used.
- **Tidy text:** paragraphs, email greetings and sign-offs, and a dictionary for names and other words that sound similar.
- **Swappable speech models:** Cohere Transcribe 2.0 Nano (454 MB, 14 languages) or Parakeet Ultra (632 MB, 25 languages).

## The pill
A small pill at the bottom of the screen shows what SayPill is doing. You can hide it when it isn't in use.

![The pill while waiting, recording, transcribing and showing a note](docs/pill.jpg)

| Settings | Speech models | Privacy |
|---|---|---|
| ![General settings](docs/settings-general.jpg) | ![Speech models](docs/settings-models.jpg) | ![Privacy page](docs/settings-privacy.jpg) |

## Requirements
macOS 14 or later. Made for Macs with Apple silicon. The Intel version builds, but hasn't been tested on a real Intel Mac.

## Build it yourself
You need Xcode with Swift 6.2 or later and the macOS 27.3 SDK or later.

```bash
./build.sh              # builds SayPill.app in this folder
./build.sh universal    # also includes Intel Macs
swift test              # runs the tests
NETWORK_TESTS=1 swift test   # also tests the model download
```

`./.build/release/saypill-dev screenshots <folder>` draws the pictures above again (after `swift build -c release`).

SayPill needs the microphone, Input Monitoring to notice the dictation key, and types through SayPill Input, a small input source of the same kind as Apple's dictation. It can put text at the cursor, but can't control other apps. SayPill copies it to `~/Library/Input Methods`; you can remove it in the settings under General. The two check each other's signature, so no other program can type through it.

Without an Apple Development certificate, SayPill can't prove who it is to SayPill Input. It then needs access to all apps instead, and macOS asks for the permissions again after every rebuild.
On first start it downloads the speech model you choose from Hugging Face, or from the copy in this repository’s [models release](https://github.com/universal-everything/saypill/releases/tag/models-1) if that doesn’t work. It checks every file against a fingerprint in the code.

## Add a speech model
Add an entry to `SpeechModel.all` in [Models.swift](Sources/SayPillKit/Models.swift): a name, the Hugging Face repository with its exact version, its files with their fingerprints ([ModelFiles.swift](Sources/SayPillKit/ModelFiles.swift)), and how to load it. The files also go into a new models release. A model needs one function: audio samples in, text out. The app takes care of the download, checks, switching and memory. Add its credit to [AboutView.swift](Sources/SayPillKit/AboutView.swift) and [NOTICE.md](NOTICE.md); a test checks this.

## Publisher
SayPill is made and published by [Universal Everything GmbH](https://universaleverything.io).

## Licence
© 2026 Universal Everything GmbH. The source is available under the [PolyForm Shield License 1.0.0](LICENSE.md): you may read, use, change and share it, also at work, but not to provide a product that competes with SayPill.

SayPill uses [FluidAudio](https://github.com/FluidInference/FluidAudio) and speech models by Cohere and Moondream, which keep their own licences. See [NOTICE.md](NOTICE.md).
