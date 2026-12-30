# Service Scout — Temporary DHCP, Local NTP, DNS, Wake-on-LAN & mDNS Discovery

Bringing up an isolated AV rack, staging switch, or bench test rig with no router shouldn't require installing heavy server daemons or editing system config files. **Service Scout** turns your Windows, Linux, or macOS laptop into a portable, zero-dependency local infrastructure box—giving you a **temporary DHCP server on a Windows laptop** (or Linux/macOS), a **local NTP server** for air-gapped clocks, custom local **DNS** overrides, **Wake-on-LAN** magic packets, and passive **mDNS `.local` service discovery** in a single standalone desktop app and headless CLI (`service_scout_cli`).

Part of the **Network Suite** alongside [**Scout Launcher**](https://github.com/Tom-McGuire/Net-App-Launcher), [**Syslog Scout**](https://github.com/Tom-McGuire/Syslog-Scout), and [**Packet Scout**](https://github.com/Tom-McGuire/Packet-Scout).

![Service Scout showing active DHCP, NTP, DNS, Wake-on-LAN, and mDNS panels with the bottom Event Inspector](docs/images/service-scout-services.png)

> **Full Documentation:** See [**`USER_MANUAL.pdf`**](USER_MANUAL.pdf) for the complete visual guide, Dark/Light mode walkthrough, CLI reference, and Network Suite integration details.

---

## Downloads & Scout Launcher

- **Recommended (Full Suite):** Download [**Scout Launcher**](https://github.com/Tom-McGuire/Net-App-Launcher) from its [**Releases page**](https://github.com/Tom-McGuire/Net-App-Launcher/releases) to install, update, and launch Service Scout with shared adapter pre-selection, Dark/Light theme sync, and the Shared Device Library.
- **Standalone Download:** Grab pre-built Windows (`.zip`), Linux (`.tar.gz`), and macOS (`.zip`) binaries—including the headless `service_scout_cli` worker—directly from [**Service-Scout Releases**](https://github.com/Tom-McGuire/Service-Scout/releases).

### Note on Windows / macOS Security Prompts
These tools are free, independent projects and are not signed with commercial certificates:
- **Windows:** If SmartScreen appears, click **More info** &rarr; **Run anyway**.
- **macOS:** Right-click `Service Scout.app`, select **Open**, and confirm (or run `xattr -c "Service Scout.app"` in Terminal).

---

## Runtime Dependencies & Privileged Ports

Service Scout has **zero external runtime dependencies** (no `dnsmasq`, `isc-dhcp-server`, `chrony`, or `avahi` required).

| Service | Protocol | Standard Port | Unprivileged Test Preset | Notes |
| :--- | :---: | :---: | :---: | :--- |
| **DHCP Server** | UDP | `67` | `6767` | RFC 2131/2132 pool, leases & static MAC reservations |
| **NTP Time Server** | UDP | `123` | `1123` | RFC 5905 Mode 4 Stratum 10 (`LOCL`) |
| **DNS Server** | UDP | `53` | `5353` | RFC 1035 A/PTR records, wildcards & upstream forwarder |
| **Wake-on-LAN** | UDP Broadcast | `9` / `7` | N/A | 102-byte Magic Packet + ARP IP-to-MAC resolver |
| **Passive mDNS** | UDP Multicast | `5353` | N/A | Passive listener on `224.0.0.251:5353` (`reusePort`) |

### Linux Privileged Ports (`< 1024`)
Grant `cap_net_bind_service` once so you can bind ports `53`, `67`, and `123` without running the GUI as root:
```bash
sudo setcap 'cap_net_bind_service=+ep' ./service_scout
```
Or switch any service to its unprivileged test preset (`6767`, `5353`, `1123`).

### Local NTP Server Test & Windows `w32time` Conflict
On Windows, the built-in **Windows Time** service (`w32time`) holds UDP port `123` exclusively (`SocketException: errno = 10013`). To run a **local NTP server test** without a **`w32time` conflict**:
1. Open PowerShell or Command Prompt as **Administrator** and stop Windows Time:
   ```powershell
   net stop w32time
   ```
2. Return to **Service Scout** and click **Start NTP** (port `123`).
3. When finished, re-enable Windows Time with `net start w32time` — or avoid stopping `w32time` entirely by selecting the unprivileged preset port **`1123`**.

---

## Key Features

### Temporary DHCP Server (RFC 2131 & RFC 2132)
- **Adapter-Aware Auto-Config:** Automatically sets **Start IP** (`Host IP + 1`), **Subnet Mask** (from CIDR prefix), and **Default Gateway** from your selected NIC.
- **Pre-Start Safety Confirmation:** Displays your selected network adapter, IPv4/CIDR, subnet mask, and a corporate/production network warning before starting any server.
- **Active Leases & Static Reservations:** Live `DISCOVER → OFFER → REQUEST → ACK / RELEASE` tracking, MAC-to-IP reservations, and optional local DNS server advertising.

### Local NTP Time Server (RFC 5905)
- Serves your host clock as a Stratum 10 (`LOCL`) Mode 4 NTPv4 server for air-gapped consoles, cameras, switches, and embedded controllers.
- Live digital clock hero (Local Time, UTC, Timezone, NTP Epoch) and real-time client sync audit feed.

### DNS Server (RFC 1035)
- Map custom hostnames (`router.lab`), suffix wildcards (`*.lab`), or global catch-alls (`*`) to IPv4 addresses, automatically resolve active DHCP lease hostnames, and optionally forward unknown queries to an upstream DNS server (`1.1.1.1` / `8.8.8.8`).

### Discover mDNS `.local` Services (Passive Bonjour Browser)
- Passively listens on multicast `224.0.0.251:5353` to **discover mDNS `.local` services** (`_sacn._udp`, `_artnet._udp`, `_dante._udp`, `_http._tcp`, `_smb._tcp`) with full `PTR`, `SRV`, `TXT`, and `A` record decoding.
- Filter by search query or service type and click **Import to DNS** to pin any discovered `.local` host directly into the local DNS Server table.

### Wake-on-LAN & Unified Event Inspector
- Broadcast 102-byte Magic Packets (UDP 9/7), auto-resolve target MACs from the OS ARP cache, and import devices from the **Shared Device Library**.
- Unified chronological **Activity Logs** across `DHCP`, `NTP`, `DNS`, `WOL`, and `mDNS`, resizable bottom **Event Inspector**, and one-click **CSV / JSON** export.

---

## Headless CLI (`service_scout_cli`) & Suite Control

Service Scout ships with a pure-Dart CLI worker (`service_scout_cli`) and loopback `SuiteControlServer` on port `44111`:

```bash
# Run headless DNS + NTP on unprivileged ports with a custom A record
service_scout_cli serve --services dns,ntp --bind 127.0.0.1 \
  --dns-port 15353 --ntp-port 11230 --dns-record console.show.local=10.10.10.50

# Start a temporary DHCP server (requires specific --bind IP and --yes guardrail)
service_scout_cli start --services dhcp --bind 192.168.10.10 \
  --dhcp-pool 192.168.10.100-192.168.10.150 --yes

# Passively discover mDNS .local services for 5 seconds
service_scout_cli mdns-discover --duration 5 --service-type _dante._udp

# Send a Wake-on-LAN magic packet
service_scout_cli wol --mac aa:bb:cc:dd:ee:ff --broadcast 192.168.10.255 --port 9

# Inspect or control a running GUI / serve instance
service_scout_cli gui status
service_scout_cli leases
service_scout_cli stop
```

---

## Building from Source & Testing

```bash
git clone https://github.com/Tom-McGuire/Service-Scout.git
cd Service-Scout
flutter pub get

# Run desktop app (linux | windows | macos)
flutter run -d linux

# Build standalone pure-Dart CLI worker
dart build cli --target=bin/service_scout_cli.dart -o build/cli

# Run static analysis and full test suite
flutter analyze
flutter test
```

---

## License

MIT License. See [LICENSE](LICENSE) for details.
