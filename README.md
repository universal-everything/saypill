# SayPill

**You talk, it types. You point, it reads. And it translates.** SayPill types what you say, reads your screen to you, and translates pages from other languages as it reads. It’s free, works offline in any app, and nothing you say or see leaves your Mac.

**[Download for Mac](https://github.com/universal-everything/saypill-mac/releases/latest/download/SayPill.dmg)** or try it with sound at [saypill.com](https://saypill.com).

![You talk, it types. You point, it reads. And it translates.](docs/social.jpg)

- **Totally free:** no trial and no subscription, also at work.
- **Totally private:** no account, no server, no tracking. Sound is dropped as soon as it’s text, and pictures of your screen are never saved or sent.
- **Totally offline:** SayPill only goes online to download its speech model and voices, and once a day to look for a new version, which you can turn off. If a language for the translation is missing, your Mac downloads it from Apple.
- **Totally open:** all of the code is here, so anyone can check this.

## You talk, it types
Hold **Fn**, say it, let go. Your words appear where your cursor is.

![A dictated email with SayPill's pill below it](docs/dictation.jpg)

- **Hands-free:** tap Fn twice to keep recording, once to stop. Esc throws it away.
- **Tidy text:** no “um” and “uh”, short paragraphs, and email greetings and sign-offs on their own lines (in English and German).
- **Your words:** a dictionary for names and special words, and shortcuts that turn a few words into a longer text.
- **History:** your last 200 dictations, only on your Mac. You can turn it off.
- **Two speech models:** Cohere Transcribe 2.0 Nano (454 MB, 14 languages) or Parakeet Ultra (632 MB, 25 languages).
- **Light on memory:** the speech model leaves memory when it isn’t used.
- **In your language:** the app comes in 32 languages. It follows the language of your Mac, or you choose one in the settings.

## You point, it reads
Read Screen is new in version 1.0 and off until you turn it on. Point at a text and press **Control + Fn**. SayPill reads from that sentence on, until you press the keys again or Esc. Option or Command instead of Control works too, if you choose it in the settings.

- **In every app:** it recognizes the text in the window under your mouse, also in PDFs and pictures.
- **Long texts:** you scroll and it keeps reading, or it scrolls by itself if you allow that.
- **Ten voices, 31 languages:** natural computer voices from Supertonic 3 (219 MB), at four speeds.

## And it translates
Point at a page in Korean, press the same keys, and hear it in English. Or in German, French, Japanese and 16 other languages.

- **On your Mac:** Apple’s translation does the work, without a server. Apple can learn which languages you use, but never the text.
- **By itself:** choose your language once, under Read Screen. Texts in your language are read as they are, texts in other languages are translated.
- **From 25 languages into 20:** texts that can’t be translated yet, such as Czech or Greek, are read in the original.
- **Needs macOS 26 or later.** Everything else works from macOS 14 on.

## The pill
A small pill at the bottom of the screen shows when SayPill is listening, writing or reading. You can hide it when it isn't in use.

![The pill while waiting, recording, transcribing, reading and showing a note](docs/pill.jpg)

| General | Read Screen |
|---|---|
| ![General settings](docs/settings-general.jpg) | ![Read Screen settings with the translation](docs/settings-reading.jpg) |
| **Speech models** | **Privacy** |
| ![Speech models](docs/settings-models.jpg) | ![Privacy page](docs/settings-privacy.jpg) |

## Requirements
macOS 14 or later, and macOS 26 or later for the translation. Made for Macs with Apple silicon. The Intel version builds, but hasn't been tested on a real Intel Mac.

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

Read Screen needs Screen Recording, to see the window under your mouse. Scrolling by itself, and pasting into a few apps that don’t accept SayPill Input, need a much bigger permission that lets an app control your Mac. It’s optional, and everything else works without it.

Without an Apple Development certificate, SayPill can't prove who it is to SayPill Input. It then needs access to all apps instead, and macOS asks for the permissions again after every rebuild.
On first start it downloads the speech model you choose from Hugging Face, or from the copy in this repository’s [models release](https://github.com/universal-everything/saypill-mac/releases/tag/models-1) if that doesn’t work. The voices for Read Screen are downloaded only if you turn it on. SayPill checks every file against a fingerprint in the code.

## Add a speech model
Add an entry to `SpeechModel.all` in [Models.swift](Sources/SayPillKit/Models.swift): a name, the Hugging Face repository with its exact version, its files with their fingerprints ([ModelFiles.swift](Sources/SayPillKit/ModelFiles.swift)), and how to load it. The files also go into a new models release. A model needs one function: audio samples in, text out. The app takes care of the download, checks, switching and memory. Add its credit to [AboutView.swift](Sources/SayPillKit/AboutView.swift) and [NOTICE.md](NOTICE.md); a test checks this.

## Publisher
SayPill is made and published by [Universal Everything GmbH](https://universaleverything.io).

## Licence
© 2026 Universal Everything GmbH. The source is available under the [PolyForm Shield License 1.0.0](LICENSE.md): you may read, use, change and share it, also at work, but not to provide a product that competes with SayPill.

SayPill uses [FluidAudio](https://github.com/FluidInference/FluidAudio), speech models by Cohere and Moondream, and voices by Supertone, which keep their own licences. See [NOTICE.md](NOTICE.md).
