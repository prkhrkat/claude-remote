# Claude Remote — iOS Control for Claude Code

## Overview

An iOS app (`claude-remote`) paired with a Mac server (`claude-bridge`) that lets you monitor and interact with running Claude Code sessions from your phone over Tailscale.

## Goals

- Full two-way interaction: see real-time output, send prompts
- Control multiple concurrent Claude Code sessions
- Secure remote access from anywhere via Tailscale
- Works with existing/running sessions on the user's personal Mac

## Non-Goals

- Starting new Claude Code sessions from the phone
- Push notifications
- Full terminal emulation (cursor movement, TUI support)
- Persistent storage of session output on the server

## System Architecture

Two components connected over Tailscale's mesh VPN:

```
┌─────────────┐         Tailscale          ┌──────────────────┐
│  iPhone      │◄──── WebSocket (JSON) ────►│  Mac             │
│  claude-remote│                           │  claude-bridge   │
└─────────────┘                            │    ├─ session 1   │
                                           │    ├─ session 2   │
                                           │    └─ session N   │
                                           └──────────────────┘
```

- `claude-bridge`: Swift Package Manager executable running on Mac
- `claude-remote`: Native SwiftUI iOS app
- Tailscale handles encryption and reachability (free personal plan)

## Server: `claude-bridge`

### Session Discovery

`claude-bridge` does **not** attach to externally-started Claude Code processes. Instead, Claude Code sessions must be started *through* `claude-bridge`. The user runs sessions via `claude-bridge` rather than bare `claude` commands:

```bash
# Instead of:
cd ~/work/my-project && claude

# You run:
claude-bridge start ~/work/my-project
```

`claude-bridge start <dir>` spawns a `claude` process in a pty within the specified directory and registers it as a managed session. The bridge server itself runs as a long-lived daemon process (`claude-bridge serve`), and the `start` subcommand communicates with it over a local Unix socket to register new sessions.

This keeps things simple — no process scanning or pty hijacking needed.

### Session Management

- Each session wraps a `claude` CLI process in a pseudo-terminal (pty), preserving ANSI output
- Sessions identified by UUID, tracked in memory
- When a session's Claude process exits, it is marked "ended" but retained in the list with its final output
- Output ring buffer: server keeps the last 1000 lines per session in memory for scrollback on attach

### WebSocket API

JSON messages over WebSocket on port 8765. All client messages include a `requestId` (string) for correlation. Server responses echo it back.

#### Client → Server

| Message | Fields | Description |
|---------|--------|-------------|
| `session.list` | `requestId` | Get all sessions with status and working directory |
| `session.attach` | `requestId`, `sessionId` | Start streaming output (sends buffered scrollback first, then live) |
| `session.detach` | `requestId`, `sessionId` | Stop streaming output |
| `session.input` | `requestId`, `sessionId`, `data` (base64) | Send input bytes to the session (supports control chars like Ctrl-C) |
| `session.signal` | `requestId`, `sessionId`, `signal` | Send a signal (e.g., `"SIGINT"`) to the Claude process |
| `session.resize` | `requestId`, `sessionId`, `cols`, `rows` | Resize the pty |

#### Server → Client

| Message | Fields | Description |
|---------|--------|-------------|
| `session.list.response` | `requestId`, `sessions[]` | List of sessions with id, status, cwd, preview |
| `session.output` | `sessionId`, `data` (base64) | Streamed terminal output |
| `session.status` | `sessionId`, `status` | Session lifecycle events. Status values: `"running"` (new session created or in progress), `"ended"` (process exited) |
| `session.attached` | `requestId`, `sessionId` | Confirm attach succeeded |
| `session.detached` | `requestId`, `sessionId` | Confirm detach succeeded |
| `error` | `requestId`, `sessionId` (optional), `originType`, `message` | Error with context about what caused it |
| `server.shutdown` | `message` | Server is shutting down — stop reconnect attempts |

#### Session List Push

The server proactively pushes `session.status` messages when sessions are created or end. Clients do not need to poll `session.list` — they fetch it once on connect and keep it updated via `session.status` events.

#### Concurrent Attach

A client can be attached to multiple sessions simultaneously. Each `session.output` message includes the `sessionId`, so the client can route output to the correct view. The iOS app supports one session view at a time, but output continues buffering for other attached sessions.

### Authentication

- Shared secret token stored in `~/.claude-bridge/token`, generated on first run
- Client sends token in WebSocket handshake via `Authorization` header
- Connections without a valid token are rejected

### Configuration

- Stored in `~/.claude-bridge/config.json`
- Defaults: bind to `0.0.0.0:8765`
- Note: binding to `0.0.0.0` exposes on all interfaces. Auth token provides the security layer; Tailscale provides the network-level isolation in practice.

### Shutdown

When `claude-bridge` receives SIGTERM or SIGINT, it sends a `server.shutdown` message to all connected clients before closing WebSocket connections. This lets the iOS app show "Bridge shutting down" instead of triggering reconnect loops.

## iOS App: `claude-remote`

### Screens

#### 1. Connection Screen
- Enter Mac's Tailscale IP and auth token
- Credentials saved to Keychain
- Shows connection status (connected / disconnected / error)

#### 2. Sessions List
- All Claude Code sessions listed with:
  - Working directory (e.g., `~/work/my-project`)
  - Status badge (running / ended)
  - Last line of output as preview
- Active sessions sorted to top
- Automatically updated via `session.status` push events

#### 3. Session View
- Scrollable output area rendering ANSI colors
- Input bar at bottom to send prompts
- Interrupt button (sends SIGINT) for stopping long-running responses
- Real-time streaming output via WebSocket
- On attach, receives scrollback buffer first for context

### Tech Choices

- SwiftUI throughout
- ANSI escape codes parsed into `AttributedString` for native rendering
- Keychain for credential storage
- Auto-reconnect with exponential backoff on WebSocket drop

## Data Flow

1. App opens → reads saved Tailscale IP + token from Keychain
2. Establishes WebSocket connection with `Authorization` header
3. Sends `session.list` to populate sessions screen
4. User taps session → `session.attach` → receives scrollback buffer, then live output streams in
5. User sends prompt → `session.input` → response streams back
6. User swipes back → `session.detach` → streaming stops, session continues on Mac

## Error Handling

| Scenario | Behavior |
|----------|----------|
| Mac not reachable (Tailscale offline) | Connection screen shows "Unreachable", retry button |
| WebSocket drops mid-session | Auto-reconnect with backoff, re-attach to last session. Output during disconnect is lost (scrollback buffer provides recent context on reattach). |
| Invalid auth token | Show error, prompt to re-enter token |
| Claude process crashes | Session marked "ended", output preserved in buffer |
| Server not running | Connection refused, app shows "Bridge not running on Mac" |
| Server shutting down | Receives `server.shutdown`, shows "Bridge shutting down", stops reconnect attempts |

## Project Structure

```
claude-app/
├── claude-bridge/          # Swift Package — Mac server
│   ├── Package.swift
│   └── Sources/
│       └── ClaudeBridge/
│           ├── main.swift
│           ├── SessionManager.swift
│           ├── Session.swift
│           ├── WebSocketServer.swift
│           └── Auth.swift
├── claude-remote/          # Xcode project — iOS app
│   └── ClaudeRemote/
│       ├── App.swift
│       ├── Views/
│       │   ├── ConnectionView.swift
│       │   ├── SessionsListView.swift
│       │   └── SessionView.swift
│       ├── Models/
│       │   ├── Session.swift
│       │   └── Message.swift
│       ├── Services/
│       │   ├── WebSocketClient.swift
│       │   └── KeychainService.swift
│       └── Utilities/
│           └── ANSIParser.swift
└── docs/
```

## Dependencies

### claude-bridge (Mac server)
- [swift-nio](https://github.com/apple/swift-nio) — async networking
- [websocket-kit](https://github.com/vapor/websocket-kit) — WebSocket server

### claude-remote (iOS app)
- URLSessionWebSocketTask (built-in, no external deps)
