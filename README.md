# Claude Remote

Control Claude CLI sessions on your Mac from your iPhone over Tailscale.

Start a Claude session on your Mac, attach to it from your phone, read its output, and send input — all in real time.

## Architecture

```
iPhone (ClaudeRemote app)
        │
        │  WebSocket — ws://<tailscale-ip>:8765
        ▼
Mac (claude-bridge server)
        │
        ├── Manages Claude processes in pseudo-terminals (PTY)
        ├── Streams output to connected iOS clients
        └── Accepts new session requests via Unix socket
```

Sessions are created on the Mac (via the `claude-bridge start` CLI) and viewed/controlled from the iPhone. Multiple devices can attach to the same session simultaneously.

---

## Requirements

- Mac running macOS 14+
- Swift 5.9+ / Xcode 15+ (for building the server)
- [Tailscale](https://tailscale.com) installed and logged in on both Mac and iPhone
- Claude CLI installed on the Mac (`which claude` should return a path)

---

## Server Setup (Mac)

### 1. Build the server

```bash
cd claude-bridge
swift build -c release
```

The binary will be at `.build/release/ClaudeBridge`.

Optionally copy it to your PATH:

```bash
cp .build/release/ClaudeBridge /usr/local/bin/claude-bridge
```

### 2. Start the server

```bash
claude-bridge serve
```

On first run it prints your auth token:

```
Auth token: a3f8c2...
Save this token in the iOS app to connect.
WebSocket server listening on 0.0.0.0:8765
```

The token is saved to `~/.claude-bridge/token` and reused on subsequent starts — you only need to copy it once.

### 3. Start a Claude session

In a separate terminal, from any project directory:

```bash
claude-bridge start /path/to/your/project
```

This spawns a Claude process in that directory and registers it with the running server.

---

## iOS App Setup

### Build & Install

Open `claude-remote/ClaudeRemote.xcodeproj` in Xcode, select your iPhone as the run destination, and hit Run.

> If you don't have an Xcode project yet, generate one with [XcodeGen](https://github.com/yonaskolb/XcodeGen):
> ```bash
> cd claude-remote && xcodegen generate
> ```

### Connect to the server

1. Open the app — you'll see the connection screen.
2. **Tailscale IP**: Run `tailscale ip -4` on your Mac and enter the result (e.g. `100.64.0.1`).
3. **Auth Token**: Copy the token printed by `claude-bridge serve` (or read it from `~/.claude-bridge/token`).
4. Tap **Connect**.

---

## Usage

- After connecting, the app shows all active Claude sessions with their working directory and a preview of the last output line.
- Tap a session to attach to it and see the full terminal output.
- Use the input field at the bottom to send text to Claude.
- The interrupt button sends `SIGINT` (equivalent to Ctrl+C).
- Sessions persist on the Mac even if you close the app — re-attach any time.

---

## Configuration

The server config lives at `~/.claude-bridge/config.json`. Defaults:

```json
{
  "host": "0.0.0.0",
  "port": 8765,
  "socketPath": "~/.claude-bridge/bridge.sock"
}
```

To use a different port, edit this file before starting the server.

---

## Security

- All WebSocket connections require a `Bearer` token in the `Authorization` header.
- The token is a 32-byte random hex string generated on first server start.
- It is stored at `~/.claude-bridge/token` with `600` permissions (owner read/write only).
- Communication is over Tailscale's encrypted WireGuard tunnel — no additional TLS needed.
