<p align="center"><img src="docs/icon.png" width="96" alt=""></p>
<h1 align="center">Paperden</h1>
<p align="center">One Android app to read, scan and sign PDF and Word files. Free, no ads, no account.<br>It has no permission to use the internet.</p>

<p align="center"><a href="https://github.com/beavercosmos/paperden/releases/latest/download/Paperden.apk"><b>Download Paperden.apk</b></a> (20 MB, Android 11 or newer)</p>

<p align="center"><img src="docs/screens.jpg" width="900" alt="Paperden: the list of files, a page being read, a signature, the tools"></p>

## What it does

- **Opens** PDF and Word files, and remembers the page where you stopped
- **Scans** paper and ID cards with the camera: finds the edges, makes it straight, saves a PDF
- **Turns** Word into PDF and PDF into Word
- **Reads out loud**, also with the screen off
- **Signs** a form with your finger
- **Makes a PDF smaller**, joins files, takes out single pages

## Your papers stay with you

Android shows every app's permissions, so you can check this yourself. Paperden does not have the internet permission. There is no account and no server. You decide when to send a file to another app or to open a link in your browser.

| Permission | What for |
|---|---|
| Camera | scanning. You can say no and use everything else |
| All files | to list your documents. You can say no and open single files |
| Notifications, playing in the background | reading out loud with the screen off |

## Install

1. Open this page on your phone and tap **Download Paperden.apk** above.
2. Open the file. Android asks if your browser may install apps. Allow it.
3. Open Paperden. If you like, switch the permission of your browser off again: Settings, Apps, your browser, Install unknown apps.

If you want to be sure that the file is the one from this page, compare it with `Paperden.apk.sha256` in the [release](https://github.com/beavercosmos/paperden/releases/latest).

## What it cannot do well yet

- On a very full desk the scanner may miss the edges of the paper. Tap **Edges** and pull the corners to the right place.
- In our tests the scanner found 91 % of 43 difficult photos of cards and 89 % of the paper photos.
- PDF to Word keeps the words, order and pictures. It does not rebuild a complicated layout.
- Very old Word files (.doc) are shown with their words, but not with their full layout.
- Only Android 11 and newer, on phones with a 64 bit ARM chip.

## Build it yourself

You need Flutter 3.50, the Android SDK with NDK, and the [OpenCV 5 Android SDK](https://opencv.org/releases/).

```
export OPENCV_ANDROID=/path/to/OpenCV-android-sdk
cd app
flutter build apk --release --target-platform android-arm64 --split-per-abi
```

The tests were written on Windows. `python testfiles/make.py` makes the test documents (it needs Windows, Google Chrome and `pip install pymupdf pypdf[crypto] pillow`), then `flutter test` in `app` runs the tests. `python tools/check_apk.py tools/spec.md <apk>` checks the permissions of the finished file (Windows, `ANDROID_HOME` set).

The code was written with [Claude Code](https://claude.com/claude-code).

## Licence

[MIT](LICENSE). Fonts and libraries of others: [THIRD_PARTY.md](THIRD_PARTY.md).
