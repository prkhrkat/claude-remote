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

### Session Management

- Each session wraps a `claude` CLI process in a pseudo-terminal (pty), preserving ANSI output
- Sessions identified by UUID, tracked in memory
- When a session's Claude process exits, it is marked "ended" but retained in the list with its final output

### WebSocket API

JSON messages over WebSocket on port 8765.

#### Client → Server

| Message | Fields | Description |
|---------|--------|-------------|
| `session.list` | — | Get all sessions with status and working directory |
| `session.attach` | `sessionId` | Start streaming output from a session |
| `session.detach` | `sessionId` | Stop streaming output |
| `session.input` | `sessionId`, `text` | Send a prompt/command to the session |
| `session.resize` | `sessionId`, `cols`, `rows` | Resize the pty |

#### Server → Client

| Message | Fields | Description |
|---------|--------|-------------|
| `session.list.response` | `sessions[]` | List of sessions with id, status, cwd, preview |
| `session.output` | `sessionId`, `data` (base64) | Streamed terminal output |
| `session.status` | `sessionId`, `status` | Session lifecycle events |
| `error` | `message` | Error responses |

### Authentication

- Shared secret token stored in `~/.claude-bridge/token`, generated on first run
- Client sends token in WebSocket handshake via `Authorization` header
- Connections without a valid token are rejected

### Configuration

- Stored in `~/.claude-bridge/config.json`
- Defaults: bind to `0.0.0.0:8765`

## iOS App: `claude-remote`

### Screens

#### 1. Connection Screen
- Enter Mac's Tailscale IP and auth token
- Credentials saved to Keychain
- Shows connection status (connected / disconnected / error)

#### 2. Sessions List
- All Claude Code sessions listed with:
  - Working directory (e.g., `~/work/my-project`)
  - Status badge (active / ended)
  - Last line of output as preview
- Active sessions sorted to top

#### 3. Session View
- Scrollable output area rendering ANSI colors
- Input bar at bottom to send prompts
- Real-time streaming output via WebSocket

### Tech Choices

- SwiftUI throughout
- ANSI escape codes parsed into `AttributedString` for native rendering
- Keychain for credential storage
- Auto-reconnect with exponential backoff on WebSocket drop

## Data Flow

1. App opens → reads saved Tailscale IP + token from Keychain
2. Establishes WebSocket connection with `Authorization` header
3. Sends `session.list` to populate sessions screen
4. User taps session → `session.attach` → output streams in
5. User sends prompt → `session.input` → response streams back
6. User swipes back → `session.detach` → streaming stops, session continues on Mac

## Error Handling

| Scenario | Behavior |
|----------|----------|
| Mac not reachable (Tailscale offline) | Connection screen shows "Unreachable", retry button |
| WebSocket drops mid-session | Auto-reconnect with backoff, re-attach to last session |
| Invalid auth token | Show error, prompt to re-enter token |
| Claude process crashes | Session marked "ended", output preserved |
| Server not running | Connection refused, app shows "Bridge not running on Mac" |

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
- [swift-nio-transport-services](https://github.com/apple/swift-nio-transport-services) — transport
- [websocket-kit](https://github.com/vapor/websocket-kit) — WebSocket server

### claude-remote (iOS app)
- URLSessionWebSocketTask (built-in, no external deps)
