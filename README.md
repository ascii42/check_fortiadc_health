# check_fortiadc_health

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)
[![Shell Script](https://img.shields.io/badge/Shell-Bash-green.svg)](https://www.gnu.org/software/bash/)
[![Monitoring](https://img.shields.io/badge/Monitoring-Icinga%2FNagios-blue.svg)](https://icinga.com/)
[![Version](https://img.shields.io/badge/version-0.0.1-orange.svg)](CHANGELOG.md)

A comprehensive Bash-based monitoring plugin for Fortinet FortiADC application delivery controllers, compatible with Icinga and Nagios monitoring systems. This plugin monitors system health, resources, HA state, virtual/real servers, SLB statistics, hardware sensors, certificates, licenses, and more — via the FortiADC REST API and/or SNMP (FORTINET-FORTIADC-MIB). FortiManager proxy access is also supported.

## Features

- **Dual Protocol**: REST API and SNMP (FORTINET-FORTIADC-MIB) — use both together or either independently
- **Comprehensive Coverage**: System info, CPU/memory/disk, HA state, virtual servers, real server pool members, SLB statistics, hardware sensors (CPU temp, PSU, fans, voltages), network interfaces, certificates, licenses, NTP, DNS, syslog destinations, load balance pools, admin security audit, DDoS status, uptime, and log monitoring
- **FortiManager Proxy**: Route API calls through FortiManager with `--fmg-device`; `--print-fmg-device-paths` lists available targets
- **Flexible Authentication**: API access token (recommended), username/password session auth, SNMPv2c, or SNMPv3
- **Session Auth Transparency**: Single-use session tokens from user/password login are handled automatically per request
- **Opt-in or Opt-out**: Use `-eX` flags to run only specific checks, or `--disable-X` to suppress individual modules from the full set
- **Granular Thresholds**: Per-metric warning/critical thresholds for CPU, memory, disk, VS/RS down counts, CPS, connections, temperature, certificate/license expiry, and more
- **Perfdata Output**: Full Nagios-compatible perfdata for all check modules — compatible with PNP4Nagios, Graphite, InfluxDB, etc.
- **Verbose & Silent Modes**: Tunable output verbosity for dashboards and automation

## Prerequisites

Ensure the following tools are installed on your monitoring server:

- **bash** (4.0 or higher)
- **curl** (for API communication)
- **jq** (for JSON parsing)
- **awk** (for text processing)
- **snmpget / snmpwalk** (optional — only required for SNMP mode, provided by net-snmp)

### Installation on Different Platforms

**Ubuntu/Debian:**
```bash
sudo apt-get update
sudo apt-get install curl jq gawk snmp
```

**RHEL/CentOS/Rocky Linux:**
```bash
sudo dnf install curl jq gawk net-snmp-utils
```

**Gentoo:**
```bash
sudo emerge net-misc/curl app-misc/jq sys-apps/gawk net-analyzer/net-snmp
```

## Installation

1. **Clone the repository:**
   ```bash
   git clone https://github.com/ascii42/check_fortiadc_health.git
   cd check_fortiadc_health
   ```

2. **Make the script executable:**
   ```bash
   chmod +x check_fortiadc_health.sh
   ```

3. **Copy to your monitoring plugins directory:**
   ```bash
   # For Icinga2
   sudo cp check_fortiadc_health.sh /usr/lib/nagios/plugins/

   # For Nagios
   sudo cp check_fortiadc_health.sh /usr/local/nagios/libexec/
   ```

## Usage

### Basic Syntax

```bash
./check_fortiadc_health.sh [-h] [-V] -H <host> { -T <token> | -U <user> -P <pass> | -SC <community> | -u <snmpuser> } [options] [-eX]
```

### Authentication

| Method | Parameters | Description |
|--------|-----------|-------------|
| API token | `-T <token>` | Recommended — create an API admin account with the `apiadmin` profile in the FortiADC GUI |
| User/password | `-U <user> -P <pass>` | Session auth — login is performed once at startup; single-use tokens are re-issued transparently |
| SNMP v2c | `-SC <community>` | SNMPv2c community string — primary for `-eSLB`, `-eHW`; fallback for other checks |
| SNMP v3 | `-u <user>` | SNMPv3 security name — security level auto-detected from provided credentials |

### Required Parameters

| Parameter | Description |
|-----------|-------------|
| `-H, --host <hostname\|IP>` | Hostname or IP address of the FortiADC (or FortiManager when using `--fmg-device`) |
| `-T, --token <token>` | REST API access token |

### Enable Flags (opt-in)

If any `-eX` flag is given, **only those modules** run. When no flags are given, all modules run (equivalent to `-A`).

| Flag | Long form | Description |
|------|-----------|-------------|
| `-eSys` | `--enable-system` | System info: model, serial number, firmware version |
| `-eRes` | `--enable-resources` | CPU%, memory%, log disk usage, system load (SNMP) |
| `-eHA` | `--enable-ha` | HA mode, current state, peer count, last state change (SNMP) |
| `-eVS` | `--enable-vs` | Virtual server availability and health state (SNMP) |
| `-eRS` | `--enable-rs` | Real server (pool member) availability — per-member status (SNMP) |
| `-eSLB` | `--enable-slb` | SLB stats: connections/sec, requests/sec, SSL CPS/RPS, concurrent connections, throughput (SNMP) |
| `-eHW` | `--enable-hardware` | Hardware health: CPU temps, PSU temp/fan/voltage/status, device fans, disk state, voltages (SNMP) |
| `-eIntf` | `--enable-intf` | Network interface link state (API primary, SNMP fallback) |
| `-eCert` | `--enable-certs` | Local certificate expiry (SNMP primary, API fallback) |
| `-eLic` | `--enable-license` | License expiry via `system_global` API |
| `-eNTP` | `--enable-ntp` | NTP server configuration via `system_global` API |
| `-eDNS` | `--enable-dns` | DNS server configuration via `system_dns` API |
| `-eSyslog` | `--enable-syslog` | Remote syslog/log destinations via `log_setting_remote` API |
| `-ePool` | `--enable-pool` | Load balance pool health via `load_balance_pool` API |
| `-eAdmin` | `--enable-admin` | Admin account security audit: 2FA status, lockout, trusted hosts (API) |
| `-eDDoS` | `--enable-ddos` | DDoS attack status (SNMP) |
| `-eUp` | `--enable-uptime` | System uptime (SNMP) |
| `-eLogwatch` | `--enable-logwatch` | Log entry monitor via API — **not included in `-A`**, must be enabled explicitly |
| `-A` | `--enable-all` | Enable all checks (default when no `-eX` flag is given) |

### Disable Flags (opt-out)

Suppress individual modules when running the full check set:

```
--disable-system    --disable-resources   --disable-ha       --disable-vs
--disable-rs        --disable-slb         --disable-hardware --disable-intf
--disable-certs     --disable-license     --disable-ntp      --disable-dns
--disable-syslog    --disable-pool        --disable-admin    --disable-ddos
--disable-uptime    --disable-logwatch
```

### Threshold Options

| Option | Default | Description |
|--------|---------|-------------|
| `-wCPU <pct>` | 80 | WARNING threshold for CPU usage in % |
| `-cCPU <pct>` | 90 | CRITICAL threshold for CPU usage in % |
| `-wMem <pct>` | 80 | WARNING threshold for memory usage in % |
| `-cMem <pct>` | 90 | CRITICAL threshold for memory usage in % |
| `--warn-disk <pct>` | 80 | WARNING threshold for log disk usage in % |
| `--crit-disk <pct>` | 90 | CRITICAL threshold for log disk usage in % |
| `--warn-vs-down <n>` | 1 | WARNING when N or more virtual servers are down |
| `--crit-vs-down <n>` | 1 | CRITICAL when N or more virtual servers are down |
| `--warn-rs-down <n>` | 1 | WARNING when N or more real server pool members are down |
| `--crit-rs-down <n>` | 1 | CRITICAL when N or more real server pool members are down |
| `--warn-cps <n>` | -1 | WARNING when connections/sec >= N (-1 = disabled) |
| `--crit-cps <n>` | -1 | CRITICAL when connections/sec >= N (-1 = disabled) |
| `--warn-conns <n>` | -1 | WARNING when concurrent connections >= N (-1 = disabled) |
| `--crit-conns <n>` | -1 | CRITICAL when concurrent connections >= N (-1 = disabled) |
| `--warn-temp <c>` | 70 | WARNING when any sensor temperature >= C °C |
| `--crit-temp <c>` | 80 | CRITICAL when any sensor temperature >= C °C |
| `--warn-intf-down <n>` | 0 | WARNING when N or more interfaces are down (0 = suppress) |
| `--crit-intf-down <n>` | 1 | CRITICAL when N or more interfaces are down |
| `--warn-cert <days>` | 30 | WARNING threshold for certificate expiry in days |
| `--crit-cert <days>` | 15 | CRITICAL threshold for certificate expiry in days |
| `--warn-lic <days>` | 30 | WARNING threshold for license expiry in days |
| `--crit-lic <days>` | 7 | CRITICAL threshold for license expiry in days |
| `--warn-pool-down <n>` | 1 | WARNING when N or more pools are not HEALTHY |
| `--crit-pool-down <n>` | 1 | CRITICAL when N or more pools are DOWN |
| `--warn-reboot-minutes <n>` | -1 | WARNING if uptime is below N minutes (-1 = disabled) |

### Filter Options

| Option | Description |
|--------|-------------|
| `--blacklist-certs <list>` | Comma-separated certificate names to skip in `-eCert` |
| `--no-admin-tfa-warn` | Suppress WARNING for admin accounts without two-factor authentication |
| `--vdom <vdom>` | Virtual domain for API queries (default: `root`) |

### FortiManager Proxy Options

| Option | Description |
|--------|-------------|
| `--fmg-device <path>` | Route API calls via FortiManager; use `-H` for the FortiManager host. Path formats: `adom/MyADOM/device/my-fortiadc` or `device/my-fortiadc` |
| `--print-fmg-device-paths` | List all available FortiADC device paths from FortiManager and exit |

### Logwatch Options

The logwatch check (`-eLogwatch`) is not part of `-A` and must be enabled explicitly.

| Option | Default | Description |
|--------|---------|-------------|
| `--logwatch-endpoint <ep>` | `log_access_list` | Log API endpoint to query |
| `--logwatch-rows <n>` | 200 | Number of log entries to fetch per check |
| `--logwatch-filter <regex>` | — | Regex to match against the message field (filter mode) |
| `--warn-logwatch <n>` | 1 | In filter mode: WARNING when match count >= N |
| `--crit-logwatch <n>` | -1 | In filter mode: CRITICAL when match count >= N (-1 = disabled) |

Without `--logwatch-filter`, severity is derived from the log entry level: `emergency/alert/critical` → CRITICAL, `error/warning` → WARNING.

### SNMP Options

| Option | Default | Description |
|--------|---------|-------------|
| `-SC, --snmp-community <community>` | — | SNMPv2c community string |
| `-u, --snmp-user <name>` | — | SNMPv3 security name — enables SNMPv3 mode |
| `-l, --snmp-auth-proto <SHA\|MD5>` | SHA | SNMPv3 authentication protocol |
| `-a, --snmp-auth-pass <password>` | — | SNMPv3 authentication passphrase (minimum 8 characters) |
| `-x, --snmp-priv-proto <AES\|DES>` | AES | SNMPv3 privacy protocol |
| `-X, --snmp-priv-pass <password>` | — | SNMPv3 privacy passphrase |
| `-L, --snmp-sec-level <level>` | auto | `noAuthNoPriv` / `authNoPriv` / `authPriv` (auto-detected from credentials) |
| `--snmp-port <port>` | 161 | SNMP UDP port |

### HTTPS Options

| Option | Description |
|--------|-------------|
| `--https-port <port>` | HTTPS/API port (default: 443) |
| `--https-verify` | Require validation of the HTTPS server certificate |
| `--https-ca-bundle <file>` | CA bundle file for server cert validation; implies `--https-verify` |

### Output Options

| Option | Description |
|--------|-------------|
| `--no-perfdata` | Suppress the perfdata section entirely (no `\|` output) |
| `-s, --silent` | Show only problem lines (suppress OK detail) |
| `-v, --verbose` | Print full per-item detail |
| `-d, --debug` | Enable bash trace output (`set -x`) |

## Examples

### Full Health Check
Check everything with default thresholds using SNMP and API token:
```bash
./check_fortiadc_health.sh -H 10.0.0.1 -T MyApiToken123 -SC public -A
```

### Check Specific Modules
System info, resources, HA, and virtual servers only:
```bash
./check_fortiadc_health.sh -H 10.0.0.1 -T MyApiToken123 -SC public -eSys -eRes -eHA -eVS -v
```

### Virtual and Real Server Thresholds
Warn when 2 pool members are down, critical at 3:
```bash
./check_fortiadc_health.sh -H 10.0.0.1 -SC public -eVS -eRS \
  --warn-vs-down 2 --crit-vs-down 3 \
  --warn-rs-down 2 --crit-rs-down 3
```

### SLB Performance Statistics
Alert when concurrent connections exceed thresholds:
```bash
./check_fortiadc_health.sh -H 10.0.0.1 -SC public -eSLB \
  --warn-conns 50000 --crit-conns 80000
```

### Hardware Health with Temperature Thresholds
```bash
./check_fortiadc_health.sh -H 10.0.0.1 -SC public -eHW \
  --warn-temp 65 --crit-temp 75
```

### Certificate and License Expiry with Custom Thresholds
```bash
./check_fortiadc_health.sh -H 10.0.0.1 -T MyApiToken123 -SC public -eCert -eLic \
  --warn-cert 60 --crit-cert 30 --warn-lic 60 --crit-lic 14
```

### Opt-out: Full Check Without SLB and Hardware
```bash
./check_fortiadc_health.sh -H 10.0.0.1 -T MyApiToken123 -SC public \
  --disable-slb --disable-hardware
```

### Reboot Detection
Alert if the appliance has been up for less than 10 minutes:
```bash
./check_fortiadc_health.sh -H 10.0.0.1 -SC public -eUp \
  --warn-reboot-minutes 10
```

### Admin Security Audit
Warn on admin accounts without 2FA configured:
```bash
./check_fortiadc_health.sh -H 10.0.0.1 -T MyApiToken123 -eAdmin
```

Suppress 2FA warnings (e.g. service accounts):
```bash
./check_fortiadc_health.sh -H 10.0.0.1 -T MyApiToken123 -eAdmin --no-admin-tfa-warn
```

### Via FortiManager Proxy
List available device paths first, then monitor:
```bash
./check_fortiadc_health.sh -H fmg.example.com -T FmgToken123 --print-fmg-device-paths

./check_fortiadc_health.sh -H fmg.example.com -T FmgToken123 \
  --fmg-device adom/MyADOM/device/fortiadc-prod -SC public -A
```

### SNMP v3
```bash
./check_fortiadc_health.sh -H 10.0.0.1 -u snmpmonitor \
  -a authpass123 -x privpass123 -eSys -eRes -eHA
```

### Log Event Monitoring
Scan recent log entries for specific patterns:
```bash
./check_fortiadc_health.sh -H 10.0.0.1 -T MyApiToken123 -eLogwatch \
  --logwatch-rows 500 --logwatch-filter "auth failure" --warn-logwatch 3
```

## Sample Output

```
[OK] - System: FortiADC-700D | SN: FADC700D0000000001 | FW: 7.0.4
[OK] - Resources: CPU: 12% (warn: 80%) Mem: 44% (warn: 80%) Disk: 22% (warn: 80%) Load: 0.15
[OK] - HA: active-passive | state: master | peers: 1
[OK] - Virtual Servers: 8 total, 8 available, 0 down
[OK] - Real Servers: 24 total, 24 up, 0 down
[OK] - SLB: CPS: 142 | RPS: 865 | SSL-CPS: 54 | Conns: 4231 | Throughput: 823 Mbps
[OK] - Hardware: CPU temps OK (max: 48°C) | PSU: OK | Fans: OK | Disk: healthy
[OK] - Interfaces: 4 checked, 4 up, 0 down
[OK] - Certificates: 3 OK (min expiry: 180d)
[OK] - License: valid (expires 2027-06-01, 536d)
[OK] - NTP: 2 server(s) configured
[OK] - DNS: primary: 8.8.8.8, secondary: 8.8.4.4
[OK] - Syslog: 1 remote destination configured
[OK] - Pools: 6 total, 6 HEALTHY
[OK] - Admin: 3 account(s), 2FA configured
[OK] - DDoS: no attack detected
[OK] - Uptime: 47d 3h 22m
| cpu=12%;80;90;0;100 mem=44%;80;90;0;100 disk=22%;80;90;0;100 load=0.15 slb_cps=142 slb_conns=4231 slb_throughput_mbps=823 ...
```

## Integration with Monitoring Systems

### Icinga2 Configuration

Create a command definition in `/etc/icinga2/conf.d/commands.conf`:

```icinga2
object CheckCommand "check_fortiadc" {
    command = [ PluginDir + "/check_fortiadc_health.sh" ]
    arguments = {
        "-H"  = "$fortiadc_host$"
        "-T"  = "$fortiadc_token$"
        "-SC" = "$fortiadc_community$"
        "-A"  = {
            set_if = "$fortiadc_check_all$"
        }
        "-v" = {
            set_if = "$fortiadc_verbose$"
        }
        "-wCPU"           = "$fortiadc_warn_cpu$"
        "-cCPU"           = "$fortiadc_crit_cpu$"
        "-wMem"           = "$fortiadc_warn_mem$"
        "-cMem"           = "$fortiadc_crit_mem$"
        "--warn-cert"     = "$fortiadc_warn_cert$"
        "--crit-cert"     = "$fortiadc_crit_cert$"
        "--warn-lic"      = "$fortiadc_warn_lic$"
        "--crit-lic"      = "$fortiadc_crit_lic$"
        "--warn-vs-down"  = "$fortiadc_warn_vs_down$"
        "--crit-vs-down"  = "$fortiadc_crit_vs_down$"
        "--no-perfdata" = {
            set_if = "$fortiadc_no_perfdata$"
        }
    }
    vars.fortiadc_warn_cpu      = 80
    vars.fortiadc_crit_cpu      = 90
    vars.fortiadc_warn_mem      = 80
    vars.fortiadc_crit_mem      = 90
    vars.fortiadc_warn_cert     = 30
    vars.fortiadc_crit_cert     = 15
    vars.fortiadc_warn_lic      = 30
    vars.fortiadc_crit_lic      = 7
    vars.fortiadc_warn_vs_down  = 1
    vars.fortiadc_crit_vs_down  = 1
    vars.fortiadc_check_all     = true
    vars.fortiadc_verbose       = false
    vars.fortiadc_no_perfdata   = false
}
```

Create a service definition:

```icinga2
apply Service "FortiADC Health" {
    check_command = "check_fortiadc"
    vars.fortiadc_host      = host.vars.fortiadc_host
    vars.fortiadc_token     = host.vars.fortiadc_token
    vars.fortiadc_community = host.vars.fortiadc_community

    assign where host.vars.fortiadc_host != ""
}
```

### Nagios Configuration

Add to `commands.cfg`:

```nagios
define command {
    command_name    check_fortiadc
    command_line    $USER1$/check_fortiadc_health.sh -H $ARG1$ -T $ARG2$ -SC $ARG3$ -A
}
```

Add to `services.cfg`:

```nagios
define service {
    use                 generic-service
    host_name           fortiadc-prod
    service_description FortiADC Health
    check_command       check_fortiadc!10.0.0.1!your-api-token-here!public
}
```

## Security Considerations

- **API Token**: Create a dedicated read-only monitoring account in the FortiADC GUI and generate an API token using the `apiadmin` profile. Avoid reusing admin credentials.
- **Credential Storage**: Store API tokens in your monitoring system's secrets store (Icinga2 constants, HashiCorp Vault, etc.) — not in plain-text config files where possible.
- **Network Access**: The monitoring server requires HTTPS (port 443) and SNMP (UDP 161) access to the FortiADC management IP.
- **Self-Signed Certificates**: The plugin uses `--insecure` with curl by default to accept FortiADC self-signed certificates. Use `--https-verify` and `--https-ca-bundle` to enforce certificate validation in hardened environments.
- **Minimal Permissions**: The API token account requires only read access. The `apiadmin` profile is sufficient for all check modules.
- **SNMP**: If using SNMP, restrict the allowed-hosts list on the FortiADC to the monitoring server IP. Use SNMPv3 with authentication and privacy where possible.
- **FortiManager Proxy**: When routing through FortiManager, the FortiManager API token only needs `read` permission on the target ADC device object.

## Troubleshooting

### Common Issues

**Authentication Failure (`[UNKNOWN] - Failed to retrieve system status`):**
- Verify the API token is correct and assigned to an account with the `apiadmin` profile
- Test connectivity: `curl -sk -H "Authorization: Bearer <token>" https://<host>/api/system_global`
- If using user/password auth (`-U/-P`), confirm the account is not locked out

**Connection Timeout:**
- Verify HTTPS (port 443) is reachable from the monitoring server to the FortiADC management IP
- Check that HTTPS administrative access is enabled on the management interface

**SNMP checks return UNKNOWN:**
- Verify SNMP is enabled on the FortiADC and the community/user credentials are correct
- Confirm the monitoring server IP is in the SNMP allowed-hosts list on the FortiADC
- Test: `snmpget -v2c -c public 10.0.0.1 .1.3.6.1.4.1.12356.112.1.1.0` (should return model string)

**`jq: command not found` / `curl: command not found`:**
- Install the missing dependency: `apt install jq curl` / `dnf install jq curl` / `emerge app-misc/jq net-misc/curl`

**`-ePool` shows all pools as UNKNOWN:**
- Confirm the API token has access to the `load_balance_pool` endpoint
- Check the VDOM: if pools are in a non-root VDOM, pass `--vdom <name>`

**`-eHW` shows no sensor data:**
- Hardware sensor data is read via SNMP only. Provide `-SC <community>` or SNMPv3 credentials

**`-eCert` returns no certificates:**
- Certificate data is read via SNMP primary. If SNMP is unavailable the plugin falls back to the API — verify at least one credential type is provided

### Debug Mode

Enable full bash trace output for deep troubleshooting:
```bash
./check_fortiadc_health.sh -H 10.0.0.1 -T MyApiToken123 -SC public -A -d 2>&1 | less
```

Or use verbose mode for readable per-module detail:
```bash
./check_fortiadc_health.sh -H 10.0.0.1 -T MyApiToken123 -SC public -eVS -eRS -v
```

## Contributing

Contributions are welcome! Please feel free to submit issues, feature requests, or pull requests.

1. Fork the repository
2. Create a feature branch (`git checkout -b feature/my-new-check`)
3. Make your changes
4. Test against a real FortiADC or a captured API/SNMP fixture
5. Submit a pull request

## License

This project is licensed under the MIT License — see the [LICENSE](LICENSE) file for details.

## Support

For support, please:
1. Review the troubleshooting section above
2. Check existing GitHub issues
3. Open a new issue with your FortiADC model, firmware version, and the full plugin output with `-d` (debug) enabled

## Author

**Felix Longardt**
- Email: monitoring@longardt.com
- GitHub: [@ascii42](https://github.com/ascii42)

## Acknowledgments

- Fortinet for the FORTINET-FORTIADC-MIB and REST API documentation
- The Icinga and Nagios communities for feedback and testing
- Contributors who have helped improve this plugin

---

**Note**: This plugin is not officially supported by Fortinet, Inc. Use at your own discretion and test thoroughly in your environment before deploying to production monitoring.
