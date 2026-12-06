# Service Scout

A portable, cross-platform local network services utility desktop application built with **Flutter Desktop** (Linux, Windows, macOS).

Part of the **Network Suite** alongside [Syslog Server](https://github.com/Tom-McGuire/Syslog-Server) and [Packet Inspector](https://github.com/Tom-McGuire/Packet-Inspector).

Designed for network engineers, embedded/IoT developers, system administrators, and testers who need to quickly spin up, configure, and monitor essential network services (**DHCP Server**, **Network Time / NTP Server**, **DNS Server**, **Wake-on-LAN**, and **Passive mDNS / Bonjour Discovery**) on demand with zero external dependencies.

---

## ✨ Features

### 🔀 Independent Service Controls
- Run **DHCP**, **NTP**, and **DNS** servers individually or all together with independent Start/Stop toggles.
- Standard privileged ports (DHCP `67`, NTP `123`, DNS `53`) alongside quick unprivileged test presets (`6767`, `1123`, `5353`).
- Clean application lifecycle: all sockets, leases, and timers are gracefully stopped and freed on window exit.

### 🌐 DHCP Server (RFC 2131 & RFC 2132)
- **Intelligent Auto-Configuration**:
  - **Starting IP (First Address)** defaults automatically to **Host IP + 1** (e.g. `10.101.1.51`), fully editable.
  - **Subnet Mask** auto-detected from active network interface CIDR prefix (e.g. `/24` &rarr; `255.255.255.0`), fully editable.
  - **Router / Default Gateway & DNS Server** pre-populated with host IP address.
  - **Local DNS Advertising**: Option to hand out host machine's IP as DNS server to resolve local hostnames.
  - **Range Size** input with real-time dynamic calculation of the **Last Address**.
- **Active Leases Table**:
  - Real-time tracking of assigned IP addresses, client MAC addresses, client hostnames, expiration countdowns, and active status.
- **Protocol Handshake**:
  - Complete `DISCOVER` &rarr; `OFFER`, `REQUEST` &rarr; `ACK`, and `RELEASE` support.

### ⏰ Network Time / NTP Server (RFC 5905)
- **Local Time Source**: Serves the host machine's local clock directly to clients.
- **RFC 5905 Compliance**: 48-byte Mode 4 server replies for client Mode 3 requests with Stratum 10 reference ID (`LOCL`).
- **Live Digital Clock Hero**:
  - High-precision display of Local Time, UTC Time, Timezone, and NTP Epoch seconds (since January 1, 1900).
- **Time Sync Audit Log**: Real-time log of client sync requests with IP, port, and response timestamps.

### 🔎 DNS Server (RFC 1035)
- **Interactive Mapping Management**:
  - Easily add, edit, and delete custom Domain/Hostname &rarr; Target IP address records (e.g. `router.local` &rarr; `192.168.1.1`).
  - Wildcard match fallback support.
- **Live Query Resolution Feed**:
  - Real-time logging of incoming DNS queries with resolution status (`RESOLVED` vs `NXDOMAIN`), transaction IDs, and client IP addresses.

### ⚡ Wake-on-LAN (WOL)
- **Magic Packet Generator**: Broadcast standard 102-byte Magic Packets (UDP port 9 or 7) to wake remote network devices.
- **ARP IP-to-MAC Resolver**: Enter the IP address of any online host on the local subnet to automatically query the system ARP cache and resolve its hardware MAC address.
- **Persistent Device Profiles**: Label and save machines with persistent local JSON storage (`wol_devices.json`) and instant one-click wake triggers.

### 📡 Passive mDNS / Bonjour Service Discovery
- **Zero-Config Multicast Monitor**: Passively binds to `224.0.0.251:5353` on the selected network interface to discover advertised `.local` hostnames and DNS-SD services (`_sacn._udp`, `_artnet._udp`, `_dante._udp`, `_http._tcp`, `_smb._tcp`) with zero external dependencies.
- **Full DNS-SD Decoding**: Parses `PTR`, `SRV`, `TXT`, and `A` resource records with DNS compression pointer support, displaying live service instances, ports, IPv4 addresses, and `TXT` key-value metadata.
- **1-Click DNS Promotion**: Search and filter discovered services, then click **Import to DNS** to pin any `.local` hostname and IPv4 address directly into the local DNS Server table.

### 📊 Unified Activity Log & Event Inspector
- Unified chronological log stream across all services with search and filtering (`ALL`, `DHCP`, `NTP`, `DNS`, `WOL`, `mDNS`).
- **Resizable Event Inspector Panel**: Vertically resizable bottom inspector with drag handle, maximize/restore toggle, and persistent height. Click any log entry or lease to inspect raw packet fields, timestamps, client addresses, and transaction details.
- **Export**: One-click export of captured logs to **CSV** or **JSON**.

### 🎨 Family Design System Alignment
- Matches the Dark Material 3 theme (`#141414` canvas, `#1E1E1E` panels, `#007ACC` accent, `#3E3E42` borders) of **Syslog Server** and **Packet Inspector**.
- Monospace formatting for IPs, MACs, ports, and timestamps.
- **Top Control Bar**: Network interface selector dropdown, elevated root privilege badge, Start All / Stop All buttons, and clear logs confirmation modal.
- **Global Error Banner**: Surfaces socket exceptions and permission requirements with instant troubleshooting tips.

---

## 🚀 Getting Started

### 🛡️ Note on Windows / macOS Security Prompts

These tools are free and independent projects and are not yet code-signed with expensive commercial certificates:

- **Windows**: If SmartScreen appears, click "More info" &rarr; "Run anyway".
- **macOS**: Right-click the `.app` file, select **Open**, and confirm the prompt (or run `xattr -c "Service Scout.app"` in Terminal).

### Prerequisites
- [Flutter SDK](https://flutter.dev) (version 3.13+ or higher)
- C/C++ build tools for your platform (e.g., `build-essential`, `clang`, `cmake`, `ninja-build` on Linux)

### Installation & Run

```bash
# Clone the repository
git clone https://github.com/Tom-McGuire/Service-Scout.git
cd Service-Scout

# Get dependencies
flutter pub get

# Run on Linux Desktop
flutter run -d linux

# Run on Windows Desktop
flutter run -d windows

# Run on macOS Desktop
flutter run -d macos
```

### Running with Privileged Ports (< 1024)
Binding standard ports (**53**, **67**, **123**) requires elevated privileges on Linux and macOS:

1. **Option A (Recommended for production/root)**:
   ```bash
   sudo ./build/linux/x64/release/bundle/service_scout
   ```
2. **Option B (Linux capability without root)**:
   ```bash
   sudo setcap 'cap_net_bind_service=+ep' build/linux/x64/release/bundle/service_scout
   ```
3. **Option C (Unprivileged testing)**:
   Use the built-in preset dropdown in each service to select unprivileged test ports:
   - DNS: `5353`
   - NTP: `1123`
   - DHCP: `6767`

### ⏰ Note for Windows NTP (Port 123)
On Windows, the built-in **Windows Time** system service (`w32time`) runs by default and binds UDP port 123 with exclusive access (`SO_EXCLUSIVEADDRUSE`).
- If you encounter `SocketException: (OS Error: errno = 10013)` when starting NTP on port 123:
  1. Open Command Prompt or PowerShell as **Administrator**.
  2. Run: `net stop w32time` (or `Stop-Service w32time`) to release UDP port 123.
  3. Return to Service Scout and click **Start NTP**.
  4. (Optional) When finished, run `net start w32time` to resume standard Windows time synchronization.
- Alternatively, you can test without stopping the service by switching NTP to the unprivileged test preset port **`1123`**.

---

## 🧪 Testing

Run the full automated test suite:

```bash
flutter test
```

Includes unit tests for DNS RFC 1035 packet encoding/decoding, NTP RFC 5905 48-byte responses, DHCP lease allocation/range calculations, DHCP handshake packet serialization, Wake-on-LAN Magic Packet generation and MAC parsing, and widget smoke tests.

---

## 📄 License

MIT License. See [LICENSE](LICENSE) for details.
