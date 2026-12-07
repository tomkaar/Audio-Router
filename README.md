# raycast-audio-poc

Per-app audio output routing on macOS, e.g. Spotify on the speakers while Zoom plays in the headphones.

- **`AudioRouter/`**: a small menu-bar helper app (Swift, macOS 26+). It routes chosen apps to chosen output devices using
  CoreAudio process taps, and exposes a JSON API on a Unix socket.
- **`raycast-extension/`**: a personal Raycast extension that lists apps and devices and talks to AudioRouter.
- **`docs/`**: the socket API contract and notes.

Status: work in progress.
