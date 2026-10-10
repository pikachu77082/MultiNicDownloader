# MultiNic

Multi-interface bandwidth aggregator for macOS. Download large files across Wi-Fi, Ethernet, and iPhone USB tethering simultaneously.

[![Platform](https://img.shields.io/badge/platform-macOS%2014%2B-blue.svg)](https://apple.com/macos)
[![Swift](https://img.shields.io/badge/Swift-6.0-orange.svg)](https://swift.org)
[![License](https://img.shields.io/badge/license-MIT-green.svg)](LICENSE)

---

## Why?

macOS routes all outgoing traffic through a single default gateway based on your service order in Network Settings. Even if you have 300 Mbps Wi-Fi, gigabit Ethernet, and 5G cellular tethering connected at the same time, any regular download (in Chrome, Safari, `curl`, or `aria2`) only ever uses one connection. The rest sit idle.

Simply calling `bind()` to a local IP address in standard POSIX sockets does not change this on macOS—the Darwin XNU kernel routes based on the routing table, not the bound source address.

**MultiNic** bypasses standard kernel routing by binding socket connections directly to Darwin's physical interface indices via `IP_BOUND_IF` (or `NWParameters.requiredInterface` in Network.framework). It partitions downloads into byte ranges, fetches them across all active adapters in parallel, and writes chunks directly to disk using lock-free APFS `pwrite`.

If you have a 150 Mbps Wi-Fi and a 250 Mbps 5G hotspot plugged in via USB, MultiNic combines them to download at ~400 Mbps.

---

## Features

- **True hardware interface bonding**: Pulls data through discrete physical adapters at the same time (Wi-Fi, USB-C/Thunderbolt Ethernet, iPhone USB Tethering, Thunderbolt bridges).
- **Auto-discovery**: Enumerates active IPv4 hardware adapters via BSD `getifaddrs` and `SystemConfiguration`. Filters out loopback (`lo0`), inactive links, and self-assigned APIPA (`169.254.x.x`) IPs.
- **Dynamic work-stealing scheduler**: Splits files into discrete chunks (4–16 MB). Faster adapters automatically pull more chunks. If one adapter drops or stalls, its chunks are retried and stolen by healthy adapters.
- **Lock-free concurrent disk writes**: Destination files are immediately pre-allocated on APFS using `fcntl(fd, F_PREALLOCATE, ...)` and `ftruncate`. Workers write incoming chunks into their offsets simultaneously via POSIX `pwrite` without thread locking.
- **Real-time telemetry**: 500ms rolling throughput tracking with EMA smoothing. Displays per-adapter bandwidth (MB/s and Mbps) and combined aggregate speed.
- **Visual chunk map**: Live interactive grid showing which chunks are pending, streaming, completed, or retrying.
- **Native macOS interface**: Built with SwiftUI for macOS Sonoma & Sequoia (macOS 14+), featuring clipboard paste detection, destination picker, pause/resume, and system completion notifications.

---

## How It Works

```
                        [ Remote Server (HTTP Range) ]
                                /        |        \
                               /         |         \
                    [Wi-Fi (en0)]  [Ethernet (en8)]  [iPhone USB (en5)]
                         \               |               /
                          \              |              /
                     Worker Pool 1  Worker Pool 2  Worker Pool 3
                          \              |              /
                           \             |             /
                            [ Work-Stealing Chunk Queue ]
                                         |
                                [ DiskStorage ]
                         APFS F_PREALLOCATE + pwrite(fd)
                                         |
                               [ Completed File ]
```

### 1. Darwin Interface Binding
On macOS, forcing a socket out of a specific physical adapter requires binding to the interface index at the kernel level:
```c
int ifindex = if_nametoindex("en0");
setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &ifindex, sizeof(ifindex));
```
In Apple's `Network.framework`, this is enforced directly on the connection parameters:
```swift
let params = NWParameters(tls: tlsOptions, tcp: tcpOptions)
params.requiredInterface = targetNWInterface // Bound physical interface
```

### 2. Chunk Work-Stealing
Before downloading, MultiNic checks server range support via HTTP `HEAD` (or a fallback `GET Range: bytes=0-0` request) and parses `Content-Disposition` for the proper filename. The file is split into chunks and pushed to a thread-safe `ChunkQueue` actor. Workers bound to each adapter continuously pop chunks. Fast connections naturally pull more work; if an interface drops out, unfulfilled chunks return to the queue for other adapters to claim.

### 3. Non-Blocking File I/O
Instead of locking a shared file handle across worker threads:
1. The target file is created and its blocks are allocated up front on APFS (`F_PREALLOCATE` + `ftruncate`).
2. Each worker streams received bytes directly to disk using `pwrite(fd, buffer, bytesRead, fileOffset)`. Since `pwrite` takes an explicit offset and does not modify the file seek pointer, workers write concurrently with zero mutex lock contention.
3. On completion, dirty pages are flushed via `fsync(fd)`.

---

## Requirements

- macOS 14.0 (Sonoma) or macOS 15.0 (Sequoia) / later
- Apple Silicon (M1/M2/M3/M4) or Intel Mac
- At least one active internet connection (two or more to aggregate bandwidth, e.g. Wi-Fi + iPhone USB Tethering)

---

## Building from Source

### Prerequisites
- Xcode 15.0 or later with command line tools installed:
  ```bash
  xcode-select --install
  ```

### Build & Run via Xcode
```bash
git clone https://github.com/YOUR_USERNAME/MultiNic.git
cd MultiNic
open MultiNicDownloader.xcodeproj
```
Select the **MultiNicDownloader** scheme and press **Cmd + R**.

### Build Standalone DMG Installer
To build the Release binary and package it into a drag-and-drop `.dmg`:
```bash
chmod +x build_dmg.sh
./build_dmg.sh
```
The output file `MultiNicDownloader.dmg` will be generated in the root directory.

---

## Project Structure

```
├── Sources/
│   ├── App/          # App entry point (MultiNicDownloaderApp.swift)
│   ├── Models/       # Interface models, chunk state, telemetry structures
│   ├── Networking/   # NetworkDetector (getifaddrs) & MultiNicEngine (IP_BOUND_IF)
│   ├── Storage/      # DiskStorage (APFS pre-allocation & pwrite)
│   ├── Telemetry/    # DownloadMetrics (rolling window speed tracking)
│   ├── ViewModels/   # AppViewModel (UI state & orchestration)
│   └── Views/        # SwiftUI components (InterfaceCard, ProgressCard, ChunkMap)
├── Resources/        # Info.plist, entitlements, app icons, DMG background
├── build_dmg.sh      # Release build & DMG packaging script
└── MultiNicDownloader.xcodeproj
```

---

## Notes & Limitations

- The remote server must support HTTP Range requests (`Accept-Ranges: bytes` or HTTP 206 Partial Content). Most file hosts, CDNs, GitHub releases, and direct download servers support this.
- Some networks or captive portals may block connections on secondary interfaces if their default gateway requires authentication.
- For tethering, connecting your iPhone via USB is recommended over Wi-Fi Hotspot for lower latency and higher sustained throughput.

---

## License

MIT License. See [LICENSE](LICENSE) for details.
