# StickMaker

A small Mac app that turns a Windows or Linux image into a bootable USB stick, then reads the stick back to check it.

> **Warning: making a stick permanently erases everything on the drive you choose.** StickMaker lists every external writable drive, including external hard disks and SSDs, not only USB sticks. Check the name and size, and unplug drives you want to keep.

## Requirements

- macOS 27 or later
- Xcode with Swift 6.2 or later, opened once to finish its setup

There is no ready-made download yet, so you build it yourself.

## Build and open

```sh
git clone https://github.com/jgoonpkg/StickMaker.git
cd StickMaker
./build.sh
open StickMaker.app
```

The app is signed only for the Mac that built it. To use it on another Mac, build it there.

## Use

1. Choose an image: a Windows installer ISO, or a Linux image that can be written directly to a stick. Unpack compressed files first.
2. Optionally paste the SHA-256 from the download page to check the image.
3. Choose the stick, click **Erase and Make Stick…** and confirm. macOS may ask for your password.
4. Wait until the check has finished before unplugging.

## Tests

```sh
swift test
```

The write tests use temporary disk images, never a real drive.
