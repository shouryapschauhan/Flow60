# Flow60

A native drag-and-drop macOS utility for converting video exports to 60 FPS with motion-compensated frame interpolation. Built in Swift with AppKit, SwiftUI and AVFoundation. Video processing runs locally with FFmpeg.

## Motion modes

**Smooth** is the default from version 1.2. Flow60 estimates motion forward and backward with a wider search, using the same interpolation method throughout the shot. This keeps gestures moving through fast passages and retains scene-cut handling. It uses H.264 CRF 15 and may take longer or produce larger files. Fast overlaps can still create distortion, and the original blur will remain.

**Adaptive** is the optional 1.1 mode. A local pass compares overlapping patches in small grayscale frames. When a patch changes sharply or many patches change together, Flow60 temporarily uses source frames for the whole image. The export stays at 60 fps. During those moments the original movement can look less smooth, especially on 24 fps video. The displayed count includes every output frame in protected intervals, including frames that already line up with the source.

This is a motion heuristic. It does not identify hands or hair, repair source blur, or guarantee detection of all distortions. Flashes, cuts and fast camera pans can also trigger protection. For variable-rate inputs the nearest-frame timing uses the nominal frame interval as an approximation.

**Standard** retains the original interpolation behavior. Choose a mode before adding files. The app remembers your choice.

## Use

1. Launch Flow60 and drop MP4, MOV or M4V files into the window.
2. Conversion starts automatically and files are processed in a queue.
3. By default an MP4 with a `-60fps` suffix is saved alongside the original. Select **Change…** to choose a different folder, or **Show in Finder** after conversion.

Flow60 preserves original files, skips clips already at 60 FPS, copies AAC audio when possible and creates unique output filenames. Non-AAC audio is converted to AAC. The converter estimates intermediate motion and includes scene-change detection. Interpolation can introduce visual artifacts in complex movement. Export timing is rounded to the nearest 60 FPS frame.

## Build

Requires macOS 13 or later, Apple's Command Line Tools and a compatible FFmpeg executable with the `minterpolate` filter and `libx264` encoder. For a self-contained app, use a standalone FFmpeg build matching your Mac architecture. The repository contains the app source and resources, not FFmpeg binaries, test videos or compiled app files.

```sh
bash build.sh /absolute/path/to/ffmpeg
open dist/Flow60.app
```

The build is locally signed. It is not Apple-notarized. No account, API key, network connection or service credits are needed during conversion.

## Verify

Use a short local test clip (24 or 30 FPS). The app also provides a command-line conversion entry point.

```sh
dist/Flow60.app/Contents/MacOS/Flow60 --convert /absolute/path/to/test.mp4
```

Use no flag for Smooth. Add `--standard` for the original behavior or `--adaptive` for the 1.1 frame holds. To run the regression tests after building, use `bash Tests/run.sh`. The tests use generated video and audio fixtures and require a full FFmpeg build including lavfi.

Check the output in Finder or QuickTime. A two-second 24 FPS sample should contain 120 frames at 60 FPS. FFmpeg can report the decoded frame count.

FFmpeg is a separate dependency governed by its own license. See [ffmpeg.org/legal.html](https://ffmpeg.org/legal.html) for redistribution information.
