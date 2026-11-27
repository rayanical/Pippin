<div align="center">
  <img src="Assets/AppIcon.png" width="96" alt="Pippin icon">

  # Pippin

  A small, floating window for keeping an eye on another app.
</div>

Pippin is a macOS menu bar app that shows a live preview of a window while you work. Choose a window with Apple's sharing picker, then move and resize the preview without interacting with the original window.

## Features

- Keep a window visible above other apps and across Spaces.
- Resize the preview while preserving the source window's aspect ratio.
- Start or stop a preview from the menu bar.
- Capture a window with ScreenCaptureKit and the macOS sharing picker.

## Requirements

- macOS 14 or later.
- Xcode Command Line Tools or Xcode to build from source.

## Build and run

From the project directory, run:

```sh
./build.sh
open build/Pippin.app
```

The build script creates an ad hoc signed app for the current Mac's architecture. It is not notarized.

## Use Pippin

1. Open Pippin and click its icon in the menu bar.
2. Click **Choose Window** and select a window in the macOS sharing picker.
3. Drag the preview to move it, or drag an edge to resize it.
4. Click **Stop Viewing** in the menu bar to close the preview.

Clicks on the preview do not control the original window. The source window must remain open. Minimized or protected content may not appear in the preview.

## Screen capture

Pippin uses Apple's ScreenCaptureKit to display the selected window. macOS may request screen capture access or show a capture indicator while the preview is active. If a preview fails, check **System Settings > Privacy & Security > Screen & System Audio Recording**.
