#!/bin/bash
#
# Monitor plugin for Fortinet FortiADC via REST API and SNMP (FORTINET-FORTIADC-MIB)
#
# Author:
#   Felix Longardt <monitoring@longardt.com>
#
# Version history:
# 0.0.1  2026-11-22  Initial release: -eSys -eRes -eHA -eVS -eRS -eSLB -eIntf
#                    -eCert -eUp; REST API (access-token or user/pass session) +
#                    SNMP v2c/v3; FortiADC-MIB OIDs; single-use session tokens
#                    handled transparently via per-request re-login with -U/-P

## VARIABLES
PROGNAME="${0##*/}"
REVISION="0.0.1"
JQ="$(which jq 2>/dev/null)"
CURL="$(which curl 2>/dev/null)"
AWK="$(which awk 2>/dev/null)"
SNMPGET="$(which snmpget 2>/dev/null)"
SNMPWALK="$(which snmpwalk 2>/dev/null)"

status_ok="[OK]"
status_warn="[WARNING]"
status_crit="[CRITICAL]"
status_unkn="[UNKNOWN]"

# FORTINET-FORTIADC-MIB OIDs
# System (fadcSystem = enterprises.12356.112.1)
_OID_SYS_MODEL=".1.3.6.1.4.1.12356.112.1.1.0"
_OID_SYS_SERIAL=".1.3.6.1.4.1.12356.112.1.2.0"
_OID_SYS_VERSION=".1.3.6.1.4.1.12356.112.1.3.0"
_OID_SYS_CPU=".1.3.6.1.4.1.12356.112.1.4.0"
_OID_SYS_MEM=".1.3.6.1.4.1.12356.112.1.5.0"
_OID_SYS_LOGDISK=".1.3.6.1.4.1.12356.112.1.6.0"
_OID_SYS_LOAD=".1.3.6.1.4.1.12356.112.1.30.0"
# HA mode (fadcSysHA = fadcSystem.200)
_OID_HA_MODE=".1.3.6.1.4.1.12356.112.1.200.1.0"
# HA runtime (fadcHA = fadcHardware.5 = .112.6.5)
_OID_HA_CURSTATE=".1.3.6.1.4.1.12356.112.6.5.2.0"
_OID_HA_PEER_COUNT=".1.3.6.1.4.1.12356.112.6.5.3.0"
_OID_HA_CHANGED_TIME=".1.3.6.1.4.1.12356.112.6.5.6.0"
_OID_HA_CHANGED_REASON=".1.3.6.1.4.1.12356.112.6.5.7.0"
# HA peer table (fadcHAPeerInfo = fadcHA.22 = .112.6.5.22)
_OID_HA_PEER_TABLE=".1.3.6.1.4.1.12356.112.6.5.22.1"
# Virtual Servers (fadcVirtualServer = fnFortiADCMib.3)
_OID_VS_TABLE=".1.3.6.1.4.1.12356.112.3.2"
# Real Servers / Pool members (fadcRS = fadcApplication.1 = .112.8.1)
_OID_RS_TABLE=".1.3.6.1.4.1.12356.112.8.1.3"
# SLB stats (fadcServerLoadBalance = fadcApplication.5 = .112.8.5)
_OID_SLB_CPS=".1.3.6.1.4.1.12356.112.8.5.1.0"
_OID_SLB_RPS=".1.3.6.1.4.1.12356.112.8.5.2.0"
_OID_SLB_SSL_CPS=".1.3.6.1.4.1.12356.112.8.5.3.0"
_OID_SLB_SSL_RPS=".1.3.6.1.4.1.12356.112.8.5.4.0"
_OID_SLB_THROUGHPUT=".1.3.6.1.4.1.12356.112.8.5.5.0"
_OID_SLB_CONNS=".1.3.6.1.4.1.12356.112.8.5.7.0"
_OID_SLB_SSL_SESS=".1.3.6.1.4.1.12356.112.8.5.8.0"
# Network port link status (fadcNetworkInfo = fadcHardware.3 = .112.6.3)
_OID_NET_TABLE=".1.3.6.1.4.1.12356.112.6.3.1"
# Local cert table (fadcLocalCertTable = fadcSysCert.1.1 = .112.1.400.1.1)
_OID_CERT_TABLE=".1.3.6.1.4.1.12356.112.1.400.1.1"
# Hardware sensors (fadcHardware = fadcHardware.X = enterprises.12356.112.6.X)
_OID_CPU_TEMP_TABLE=".1.3.6.1.4.1.12356.112.6.1.1"    # fadcCPUTable:         col2=name, col3=temp (°C)
_OID_PSU_TABLE=".1.3.6.1.4.1.12356.112.6.2.1"          # fadcPSUTable:         col2=name, col3=temp, col4=fanspd, col5=fanstat (Good/N/A), col6=volt, col7=status (Good/Error)
_OID_DEV_TEMP_TABLE=".1.3.6.1.4.1.12356.112.6.4.1.1"  # fadcDeviceTempTable:  col2=name, col3=temp (°C)
_OID_DEV_FAN_TABLE=".1.3.6.1.4.1.12356.112.6.4.2.1"   # fadcDeviceFanTable:   col2=name, col3=speed (rpm), col4=status ("0"=good, "1"=bad/removed)
_OID_HW_DISK_STATUS=".1.3.6.1.4.1.12356.112.6.8.0"    # fadcLogDiskStatus:    0=healthy, 1=not healthy, -1=can't get
_OID_HW_VOLTAGE=".1.3.6.1.4.1.12356.112.6.6.0"        # fadcVoltage:          milli-volts
_OID_HW_PSU_VOLTAGE=".1.3.6.1.4.1.12356.112.6.7.0"    # fadcPowerSupplyVoltage: system voltage (mV)
# System per-CPU usage (fadcSystem.40 = .112.1.40)
_OID_CPU_USAGE_TABLE=".1.3.6.1.4.1.12356.112.1.40.1"  # fadcSysCpuUsageTable: col2=name, col3=2sec%, col4=1min%, col5=5min%
# Security
_OID_DDOS_STATUS=".1.3.6.1.4.1.12356.112.7.1.0"       # fadcDDoSAttackStatus: 0=no attack, 1=attacking
# SLB (supplement to fadcServerLoadBalance)
_OID_SLB_SSL_THROUGHPUT=".1.3.6.1.4.1.12356.112.8.5.6.0"  # fadcClientSideSSLThroughput (kbps)
# Standard
_OID_SYSUPTIME=".1.3.6.1.2.1.1.3.0"
_OID_SYSNAME=".1.3.6.1.2.1.1.5.0"

exit_unknown() {
    echo "${status_unkn} - ${1}"
    exit 3
}

print_revision() { echo "${1} - v${2}"; }
print_usage()    { echo "Usage: ${PROGNAME} [-h] [-V] -H <host> { -T <token> | -U <user> -P <pass> | -SC <community> | -u <snmpuser> } [options] [-eX]"; }

print_fmg_device_paths() {
    if [[ -z "${api_token}" && -z "${_fmg_session}" ]]; then
        exit_unknown "FortiManager API access required: provide -T <token> or -U/-P credentials"
    fi
    local _fmg_payload='{
        "method": "get",
        "id": 1,
        "params": [{"url": "/dvmdb/device", "option": ["extra info"]}]
    }'
    local _jq_expr='
        ( .result[]?.data[]? // .result.data[]? | select(.name != null) ) |
        ( select(."extra info".adom != null and ."extra info".adom != "root") | "adom/" + ."extra info".adom + "/device/" + .name ),
        ( select(."extra info".adom == null or ."extra info".adom == "root") | "device/" + .name )
    '
    if [[ -n "${api_token}" ]]; then
        ${CURL} ${CURL_OPTS} -X POST "${FADC_FMG_API}" \
            -H "Authorization: Bearer ${api_token}" \
            -H "Content-Type: application/json" \
            -d "${_fmg_payload}" | ${JQ} -r "${_jq_expr}" 2>/dev/null
    else
        _fmg_payload=$(${JQ} -n --arg s "${_fmg_session}" --argjson p "${_fmg_payload}" '$p + {session: $s}')
        ${CURL} ${CURL_OPTS} -X POST "${FADC_FMG_API}" \
            -H "Content-Type: application/json" \
            -d "${_fmg_payload}" | ${JQ} -r "${_jq_expr}" 2>/dev/null
    fi
}

print_help() {
    print_revision "${PROGNAME}" "${REVISION}"
    echo ""
    print_usage
    cat << EOM


 This plugin monitors Fortinet FortiADC via the REST API (https://<host>/api/)
 and/or SNMP (FORTINET-FORTIADC-MIB).  By default the HTTPS server certificate
 is NOT verified (--insecure).  Customize with --https-* options.

Options:
 -h, --help           Print detailed help screen
 -V, --version        Print version information

 Connection:
 -H, --host <host>    FortiADC hostname/IP (or FortiManager when --fmg-device used)
 --https-port <port>  HTTPS/API port (default: 443)
 --https-verify       Require validation of the HTTPS server certificate
 --https-ca-bundle <file>
                      CA bundle to validate the server cert; implies --https-verify
 --vdom <vdom>        Virtual domain for API queries (default: root)

 API Authentication (direct to FortiADC):
 -T, --token <token>  REST API access token (apiadmin profile; persistent/reusable)
 -U, --user <user>    Admin username (session auth; login once at startup)
 -P, --pass <pass>    Admin password

 FortiManager proxy (route API calls via FortiManager):
 --fmg-device <path>  Target FortiADC via FortiManager, e.g.:
                      adom/MyADOM/device/my-fortiadc or device/my-fortiadc
                      Use -H for FortiManager host; -T or -U/-P for FMG auth.
 --print-fmg-device-paths
                      List available FortiADC device paths from FortiManager and exit.

 SNMP (fallback for all checks; primary for -eSLB/-eHW):
 -SC, --snmp-community <community>   SNMPv2c community string
 -u,  --snmp-user <name>             SNMPv3 security name
 -l,  --snmp-auth-proto <SHA|MD5>    SNMPv3 auth protocol (default: SHA)
 -a,  --snmp-auth-pass <pass>        SNMPv3 auth passphrase (min 8 chars)
 -x,  --snmp-priv-proto <AES|DES>    SNMPv3 privacy protocol (default: AES)
 -X,  --snmp-priv-pass <pass>        SNMPv3 privacy passphrase (min 8 chars)
 -L,  --snmp-sec-level <level>       noAuthNoPriv|authNoPriv|authPriv (auto-detected)
 --snmp-port <port>                  SNMP UDP port (default: 161)

 Enable flags (opt-in; if any -eX given, only those run):
 -eSys,  --enable-system      System info: model, serial, firmware version
 -eRes,  --enable-resources   CPU, memory, log disk, load (SNMP)
   -wCPU <pct>                CPU warning % (default: 80)
   -cCPU <pct>                CPU critical % (default: 90)
   -wMem <pct>                Memory warning % (default: 80)
   -cMem <pct>                Memory critical % (default: 90)
   --warn-disk <pct>          Log disk warning % (default: 80)
   --crit-disk <pct>          Log disk critical % (default: 90)
 -eHA,   --enable-ha          HA mode, state and peer status (SNMP)
 -eVS,   --enable-vs          Virtual server health (SNMP)
   --warn-vs-down <n>         WARNING when N+ VS down (default: 1)
   --crit-vs-down <n>         CRITICAL when N+ VS down (default: 1)
 -eRS,   --enable-rs          Real server (pool member) health (SNMP)
   --warn-rs-down <n>         WARNING when N+ pool members down (default: 1)
   --crit-rs-down <n>         CRITICAL when N+ pool members down (default: 1)
 -eSLB,  --enable-slb         SLB stats: CPS, RPS, concurrent connections (SNMP)
   --warn-cps <n>             WARNING when CPS >= N (-1=off, default: -1)
   --crit-cps <n>             CRITICAL when CPS >= N (-1=off, default: -1)
   --warn-conns <n>           WARNING when concurrent conns >= N (-1=off, default: -1)
   --crit-conns <n>           CRITICAL when concurrent conns >= N (-1=off, default: -1)
 -eHW,   --enable-hardware    Hardware health: PSU, fans, temps, disk state (SNMP)
   --warn-temp <c>            WARNING when sensor temperature >= C°C (default: 70)
   --crit-temp <c>            CRITICAL when sensor temperature >= C°C (default: 80)
 -eIntf, --enable-intf        Interface availability (API primary, SNMP fallback)
   --warn-intf-down <n>       WARNING when N+ interfaces down (default: 0=suppress)
   --crit-intf-down <n>       CRITICAL when N+ interfaces down (default: 1)
 -eCert, --enable-certs       Local certificate expiry (SNMP primary, API fallback)
   --warn-cert <days>         WARNING when cert expires in < N days (default: 30)
   --crit-cert <days>         CRITICAL when cert expires in < N days (default: 15)
   --blacklist-certs <list>   Comma-separated cert names to skip
 -eLic,  --enable-license     License expiry via system_global API
   --warn-lic <days>          WARNING when license expires in < N days (default: 30)
   --crit-lic <days>          CRITICAL when license expires in < N days (default: 7)
 -eNTP,  --enable-ntp         NTP server configuration via system_global API
 -eDNS,  --enable-dns         DNS server configuration via system_dns API
 -eSyslog, --enable-syslog    Remote log destinations via log_setting_remote API
                              (classic syslogd config not visible via API on this fw)
 -ePool, --enable-pool        Load balance pool health via load_balance_pool API
   --warn-pool-down <n>       WARNING when N+ pools are not HEALTHY (default: 1)
   --crit-pool-down <n>       CRITICAL when N+ pools are DOWN (default: 1)
 -eAdmin, --enable-admin      Admin account security audit via system_admin API
   --no-admin-tfa-warn        Suppress WARNING for admins without 2FA
 -eDDoS, --enable-ddos        DDoS attack status (SNMP)
 -eUp,   --enable-uptime      System uptime (SNMP)
   --warn-reboot-minutes <n>  WARNING if uptime < N minutes (-1=off, default: -1)
 -eLogwatch, --enable-logwatch   Log entry monitor via API (not included in -A; explicit only)
   --logwatch-endpoint <ep>   Log API endpoint (default: log_access_list)
   --logwatch-rows <n>        Entries to fetch per check (default: 200)
   --logwatch-filter <regex>  Regex to match against message field (filter mode)
   --warn-logwatch <n>        In filter mode: WARNING if N+ matches (default: 1)
   --crit-logwatch <n>        In filter mode: CRITICAL if N+ matches; -1=off (default: -1)
 -A,     --enable-all         Enable all checks (default when no -eX given)

 Disable flags (suppress individual checks when using -A):
 --disable-system  --disable-resources  --disable-ha  --disable-vs
 --disable-rs      --disable-slb        --disable-hardware  --disable-intf
 --disable-certs   --disable-license    --disable-ntp  --disable-ddos
 --disable-dns     --disable-syslog     --disable-pool    --disable-admin
 --disable-uptime  --disable-logwatch

 Output options:
 --no-perfdata     Suppress performance data
 -s, --silent      Only output problem lines
 -v, --verbose     Show all detail lines
 -d, --debug       Enable bash debug trace (set -x)

Example: ${PROGNAME} -H 10.0.0.1 -SC public -A
         ${PROGNAME} -H 10.0.0.1 -U admin -P secret -SC public -A
         ${PROGNAME} -H 10.0.0.1 -T myapitoken -eIntf
         ${PROGNAME} -H 10.0.0.1 -SC public -eVS --warn-vs-down 2 --crit-vs-down 3
         ${PROGNAME} -H 10.0.0.1 -SC public -eCert --warn-cert 60 --crit-cert 30

EOM
}

## BEGIN
while [[ -n "${1}" ]]; do
    case "${1}" in
    -h|--help)      print_help; exit 0 ;;
    -V|--version)   print_revision "${PROGNAME}" "${REVISION}"; exit 0 ;;
    -H|--host)      shift; fadc_host="${1}" ;;
    --https-port)   shift; fadc_port="${1}" ;;
    --https-verify)        https_verify=1 ;;
    --https-ca-bundle)     shift; https_ca_bundle="${1}" ;;
    --vdom)         shift; fadc_vdom="${1}" ;;
    -T|--token)     shift; api_token="${1}" ;;
    -U|--user)      shift; api_user="${1}" ;;
    -P|--pass)      shift; api_pass="${1}" ;;
    --fmg-device)   shift; fmg_device="${1}"; fmg_api_required=1 ;;
    --print-fmg-device-paths) print_fmg_device_paths=1; fmg_api_required=1 ;;
    -SC|--snmp-community)  shift; snmp_community="${1}" ;;
    -u|--snmp-user)        shift; snmp_user="${1}" ;;
    -l|--snmp-auth-proto)  shift; snmp_auth_proto="${1}" ;;
    -a|--snmp-auth-pass)   shift; snmp_auth_pass="${1}" ;;
    -x|--snmp-priv-proto)  shift; snmp_priv_proto="${1}" ;;
    -X|--snmp-priv-pass)   shift; snmp_priv_pass="${1}" ;;
    -L|--snmp-sec-level)   shift; snmp_sec_level="${1}" ;;
    --snmp-port)           shift; snmp_port="${1}" ;;
    -eSys|--enable-system)    enable_sys=1 ;;
    -eRes|--enable-resources) enable_res=1 ;;
    -eHA|--enable-ha)         enable_ha=1 ;;
    -eVS|--enable-vs)         enable_vs=1 ;;
    -eRS|--enable-rs)         enable_rs=1 ;;
    -eSLB|--enable-slb)       enable_slb=1 ;;
    -eHW|--enable-hardware)   enable_hw=1 ;;
    -eIntf|--enable-intf)     enable_intf=1 ;;
    -eCert|--enable-certs)    enable_cert=1 ;;
    -eLic|--enable-license)   enable_lic=1 ;;
    -eNTP|--enable-ntp)       enable_ntp=1 ;;
    -eDNS|--enable-dns)       enable_dns=1 ;;
    -eSyslog|--enable-syslog) enable_syslog=1 ;;
    -ePool|--enable-pool)     enable_pool=1 ;;
    -eAdmin|--enable-admin)   enable_admin=1 ;;
    -eDDoS|--enable-ddos)     enable_ddos=1 ;;
    -eUp|--enable-uptime)     enable_up=1 ;;
    -eLogwatch|--enable-logwatch) enable_logwatch=1 ;;
    -A|--enable-all)          enable_all=1 ;;
    --disable-system)    disable_sys=1 ;;
    --disable-resources) disable_res=1 ;;
    --disable-ha)        disable_ha=1 ;;
    --disable-vs)        disable_vs=1 ;;
    --disable-rs)        disable_rs=1 ;;
    --disable-slb)       disable_slb=1 ;;
    --disable-hardware)  disable_hw=1 ;;
    --disable-intf)      disable_intf=1 ;;
    --disable-certs)     disable_cert=1 ;;
    --disable-license)   disable_lic=1 ;;
    --disable-ntp)       disable_ntp=1 ;;
    --disable-dns)       disable_dns=1 ;;
    --disable-syslog)    disable_syslog=1 ;;
    --disable-pool)      disable_pool=1 ;;
    --disable-admin)     disable_admin=1 ;;
    --disable-ddos)      disable_ddos=1 ;;
    --warn-pool-down)    shift; warn_pool_down="${1}" ;;
    --crit-pool-down)    shift; crit_pool_down="${1}" ;;
    --no-admin-tfa-warn) no_admin_tfa_warn=1 ;;
    --disable-uptime)    disable_up=1 ;;
    --disable-logwatch)  disable_logwatch=1 ;;
    --logwatch-endpoint) shift; logwatch_endpoint="${1}" ;;
    --logwatch-rows)     shift; logwatch_rows="${1}" ;;
    --logwatch-filter)   shift; logwatch_filter="${1}" ;;
    --warn-logwatch)     shift; warn_logwatch="${1}" ;;
    --crit-logwatch)     shift; crit_logwatch="${1}" ;;
    -wCPU)             shift; warn_cpu="${1}" ;;
    -cCPU)             shift; crit_cpu="${1}" ;;
    -wMem)             shift; warn_mem="${1}" ;;
    -cMem)             shift; crit_mem="${1}" ;;
    --warn-disk)       shift; warn_disk="${1}" ;;
    --crit-disk)       shift; crit_disk="${1}" ;;
    --warn-vs-down)    shift; warn_vs_down="${1}" ;;
    --crit-vs-down)    shift; crit_vs_down="${1}" ;;
    --warn-rs-down)    shift; warn_rs_down="${1}" ;;
    --crit-rs-down)    shift; crit_rs_down="${1}" ;;
    --warn-cps)        shift; warn_cps="${1}" ;;
    --crit-cps)        shift; crit_cps="${1}" ;;
    --warn-conns)      shift; warn_conns="${1}" ;;
    --crit-conns)      shift; crit_conns="${1}" ;;
    --warn-temp)       shift; warn_temp="${1}" ;;
    --crit-temp)       shift; crit_temp="${1}" ;;
    --warn-intf-down)  shift; warn_intf_down="${1}" ;;
    --crit-intf-down)  shift; crit_intf_down="${1}" ;;
    --warn-cert)       shift; warn_cert="${1}" ;;
    --crit-cert)       shift; crit_cert="${1}" ;;
    --blacklist-certs|--blacklist-cert) shift; cert_blacklist="${1}" ;;
    --warn-lic)        shift; warn_lic="${1}" ;;
    --crit-lic)        shift; crit_lic="${1}" ;;
    --warn-reboot-minutes) shift; warn_reboot_minutes="${1}" ;;
    --no-perfdata)  no_perfdata=1 ;;
    -s|--silent)    silent=1 ;;
    -v|--verbose)   verbose=1 ;;
    -d|--debug)     debug=1 ;;
    *)              exit_unknown "Unknown parameter: ${1}" ;;
    esac
    shift
done

[[ -z "${JQ}" ]]        && exit_unknown "jq not found (install jq)"
[[ -z "${CURL}" ]]      && exit_unknown "curl not found"
[[ -z "${fadc_host}" ]] && exit_unknown "Host (-H) is required"
[[ -z "${api_token}" && -z "${api_user}" && -z "${snmp_community}" && -z "${snmp_user}" ]] && \
    exit_unknown "At least one of -T / -U -P / -SC / -u is required"

# Defaults
[[ -z "${fadc_port}" ]]           && fadc_port=443
[[ -z "${fadc_vdom}" ]]           && fadc_vdom="root"
[[ -z "${warn_cpu}" ]]            && warn_cpu=80
[[ -z "${crit_cpu}" ]]            && crit_cpu=90
[[ -z "${warn_mem}" ]]            && warn_mem=80
[[ -z "${crit_mem}" ]]            && crit_mem=90
[[ -z "${warn_disk}" ]]           && warn_disk=80
[[ -z "${crit_disk}" ]]           && crit_disk=90
[[ -z "${warn_vs_down}" ]]        && warn_vs_down=1
[[ -z "${crit_vs_down}" ]]        && crit_vs_down=1
[[ -z "${warn_rs_down}" ]]        && warn_rs_down=1
[[ -z "${crit_rs_down}" ]]        && crit_rs_down=1
[[ -z "${warn_cps}" ]]            && warn_cps=-1
[[ -z "${crit_cps}" ]]            && crit_cps=-1
[[ -z "${warn_conns}" ]]          && warn_conns=-1
[[ -z "${crit_conns}" ]]          && crit_conns=-1
[[ -z "${warn_intf_down}" ]]      && warn_intf_down=0
[[ -z "${crit_intf_down}" ]]      && crit_intf_down=1
[[ -z "${warn_cert}" ]]           && warn_cert=30
[[ -z "${crit_cert}" ]]           && crit_cert=15
[[ -z "${warn_lic}" ]]            && warn_lic=30
[[ -z "${crit_lic}" ]]            && crit_lic=7
[[ -z "${warn_reboot_minutes}" ]] && warn_reboot_minutes=-1
[[ -z "${logwatch_endpoint}" ]]   && logwatch_endpoint="log_access_list"
[[ -z "${logwatch_rows}" ]]       && logwatch_rows=200
[[ -z "${warn_logwatch}" ]]       && warn_logwatch=1
[[ -z "${crit_logwatch}" ]]       && crit_logwatch=-1
[[ -z "${warn_pool_down}" ]]      && warn_pool_down=1
[[ -z "${crit_pool_down}" ]]      && crit_pool_down=1
[[ -z "${warn_temp}" ]]           && warn_temp=70
[[ -z "${crit_temp}" ]]           && crit_temp=80
[[ -z "${snmp_auth_proto}" ]]     && snmp_auth_proto="SHA"
[[ -z "${snmp_priv_proto}" ]]     && snmp_priv_proto="AES"
[[ -z "${snmp_port}" ]]           && snmp_port=161

[[ -n "${debug}" ]] && { echo "Debug mode ON." 1>&2; set -x; }

# CURL options
if [[ -n "${https_ca_bundle}" ]]; then
    export CURL_CA_BUNDLE="${https_ca_bundle}"
    https_verify=1
fi
CURL_OPTS="--max-time 30"
[[ -z "${https_verify}" ]] && CURL_OPTS="--insecure ${CURL_OPTS}"
[[ -n "${debug}" ]] && CURL_OPTS="-v ${CURL_OPTS}" || CURL_OPTS="--silent ${CURL_OPTS}"

# Auto-enable all when no explicit -eX given
[[
    -z "${enable_sys}"  && -z "${enable_res}"  && -z "${enable_ha}"   &&
    -z "${enable_vs}"   && -z "${enable_rs}"   && -z "${enable_slb}"  &&
    -z "${enable_hw}"   && -z "${enable_intf}" && -z "${enable_cert}" &&
    -z "${enable_lic}"  && -z "${enable_ntp}"  && -z "${enable_ddos}" &&
    -z "${enable_dns}"  && -z "${enable_syslog}" &&
    -z "${enable_pool}" && -z "${enable_admin}"  &&
    -z "${enable_up}"   && -z "${enable_all}"
]] && enable_all=1

# ---------------------------------------------------------------------------
# API helpers
# ---------------------------------------------------------------------------
_api_avail=""
[[ -n "${api_token}" || ( -n "${api_user}" && -n "${api_pass}" ) ]] && _api_avail=1

FADC_API_BASE="/api"
FADC_DIRECT_API="https://${fadc_host}:${fadc_port}${FADC_API_BASE}"
FADC_FMG_API="https://${fadc_host}:${fadc_port}/jsonrpc"

_fadc_cookie_jar=""
_fadc_session_token=""
_fmg_session=""

# ---------------------------------------------------------------------------
# Auth: FortiManager proxy mode vs direct FortiADC
# ---------------------------------------------------------------------------
if [[ -n "${fmg_api_required}" ]]; then
    # FMG mode: authenticate to FortiManager
    if [[ -n "${api_user}" && -n "${api_pass}" ]]; then
        _fmg_login_payload=$(${JQ} -n \
            --arg u "${api_user}" --arg p "${api_pass}" \
            '{method:"exec",params:[{url:"/sys/login/user",data:{user:$u,passwd:$p}}]}')
        _fmg_session=$(${CURL} ${CURL_OPTS} -X POST \
            -H "Content-Type: application/json" \
            -d "${_fmg_login_payload}" "${FADC_FMG_API}" | \
            ${JQ} -r '.session // empty' 2>/dev/null)
    fi
    if [[ -z "${api_token}" && -z "${_fmg_session}" ]]; then
        exit_unknown "FortiManager auth failed: provide -T token or valid -U/-P credentials"
    fi
    _fmg_logout() {
        [[ -z "${_fmg_session}" ]] && return
        local _p
        _p=$(${JQ} -n --arg s "${_fmg_session}" \
            '{method:"exec",params:[{url:"/sys/logout"}],session:$s}')
        ${CURL} ${CURL_OPTS} -X POST -H "Content-Type: application/json" \
            -d "${_p}" "${FADC_FMG_API}" >/dev/null 2>&1 || true
        _fmg_session=""
    }
    trap '_fmg_logout 2>/dev/null' EXIT
    _fadc_api_get() {
        local _path="${1}" _params="${2:-}"
        local _resource="${FADC_API_BASE}/${_path}"
        [[ -n "${_params}" ]] && _resource="${_resource}?${_params}"
        local _fmg_p
        _fmg_p=$(${JQ} -n --arg tgt "${fmg_device}" --arg res "${_resource}" \
            '{method:"exec",params:[{url:"/sys/proxy/json",
            data:{action:"get",resource:$res,target:[$tgt]}}]}')
        if [[ -n "${api_token}" ]]; then
            ${CURL} ${CURL_OPTS} -X POST \
                -H "Content-Type: application/json" \
                -H "Authorization: Bearer ${api_token}" \
                -d "${_fmg_p}" "${FADC_FMG_API}" | \
                ${JQ} '.result[0].data[0].response' 2>/dev/null
        else
            _fmg_p=$(${JQ} -n --arg s "${_fmg_session}" --argjson p "${_fmg_p}" '$p + {session:$s}')
            ${CURL} ${CURL_OPTS} -X POST \
                -H "Content-Type: application/json" \
                -d "${_fmg_p}" "${FADC_FMG_API}" | \
                ${JQ} '.result[0].data[0].response' 2>/dev/null
        fi
    }
elif [[ -n "${api_token}" ]]; then
    # Direct token auth
    _fadc_api_get() {
        local _path="${1}" _params="${2:-}"
        local _url="${FADC_DIRECT_API}/${_path}"
        [[ -n "${_params}" ]] && _url="${_url}?${_params}"
        ${CURL} ${CURL_OPTS} \
            -H "Content-Type: application/json" -H "Accept: application/json" \
            -H "Authorization: Bearer ${api_token}" "${_url}" 2>/dev/null
    }
elif [[ -n "${api_user}" && -n "${api_pass}" ]]; then
    # Direct session auth (login once; both Bearer + Cookie required per guide)
    _fadc_cookie_jar=$(mktemp "/tmp/.fadc_cj_XXXXXX")
    _login_resp=$(${CURL} ${CURL_OPTS} \
        -c "${_fadc_cookie_jar}" \
        -H "Content-Type: application/json" -H "Accept: application/json" \
        -X POST "${FADC_DIRECT_API}/user/login" \
        -d "{\"username\":\"${api_user}\",\"password\":\"${api_pass}\"}" 2>/dev/null)
    _fadc_session_token=$(echo "${_login_resp}" | ${JQ} -r '.token // empty' 2>/dev/null)
    if [[ -z "${_fadc_session_token}" ]]; then
        rm -f "${_fadc_cookie_jar}"
        exit_unknown "FortiADC login failed for user '${api_user}' on ${fadc_host}:${fadc_port} (check credentials)"
    fi
    _fadc_logout() {
        ${CURL} ${CURL_OPTS} \
            -c "${_fadc_cookie_jar}" -b "${_fadc_cookie_jar}" \
            -H "Authorization: Bearer ${_fadc_session_token}" \
            "${FADC_DIRECT_API}/user/logout" >/dev/null 2>&1 || true
        rm -f "${_fadc_cookie_jar}"
        _fadc_session_token=""; _fadc_cookie_jar=""
    }
    trap '_fadc_logout 2>/dev/null' EXIT
    _fadc_api_get() {
        local _path="${1}" _params="${2:-}"
        local _url="${FADC_DIRECT_API}/${_path}"
        [[ -n "${_params}" ]] && _url="${_url}?${_params}"
        ${CURL} ${CURL_OPTS} \
            -c "${_fadc_cookie_jar}" -b "${_fadc_cookie_jar}" \
            -H "Content-Type: application/json" -H "Accept: application/json" \
            -H "Authorization: Bearer ${_fadc_session_token}" "${_url}" 2>/dev/null
    }
else
    # SNMP-only: stub out API
    _fadc_api_get() { return 1; }
fi

_api_ok() {
    local _resp="${1}"
    [[ -z "${_resp}" ]] && return 1
    local _chk
    _chk=$(echo "${_resp}" | ${JQ} -r '
        if type == "object" and has("payload") then
            if (.error == null or .error == false or .error == 0) then "ok" else "err" end
        else "no_payload" end
    ' 2>/dev/null)
    [[ "${_chk}" == "ok" ]] || return 1
    return 0
}

# ---------------------------------------------------------------------------
# SNMP helpers
# ---------------------------------------------------------------------------
_snmp_avail=""
if [[ -n "${SNMPGET}" && ( -n "${snmp_user}" || -n "${snmp_community}" ) ]]; then
    if [[ -n "${snmp_user}" ]]; then
        if [[ -n "${snmp_auth_pass}" && ${#snmp_auth_pass} -lt 8 ]]; then
            exit_unknown "SNMPv3 auth passphrase too short (USM requires minimum 8 characters)"
        fi
        if [[ -n "${snmp_priv_pass}" && ${#snmp_priv_pass} -lt 8 ]]; then
            exit_unknown "SNMPv3 priv passphrase too short (USM requires minimum 8 characters)"
        fi
        _snmp_sec="${snmp_sec_level}"
        if [[ -z "${_snmp_sec}" ]]; then
            if   [[ -n "${snmp_auth_pass}" && -n "${snmp_priv_pass}" ]]; then _snmp_sec="authPriv"
            elif [[ -n "${snmp_auth_pass}" ]]; then _snmp_sec="authNoPriv"
            else _snmp_sec="noAuthNoPriv"; fi
        fi
        _snmp_avail=1
        _snmp_get() {
            local _raw _rc
            local -a _cmd=("${SNMPGET}" -v3 -u "${snmp_user}" -l "${_snmp_sec}" -Ovq -t 5 -r 1)
            [[ -n "${snmp_auth_pass}" ]] && _cmd+=(-a "${snmp_auth_proto}" -A "${snmp_auth_pass}")
            [[ -n "${snmp_priv_pass}" ]] && _cmd+=(-x "${snmp_priv_proto}" -X "${snmp_priv_pass}")
            _raw=$("${_cmd[@]}" "${fadc_host}:${snmp_port}" "${1}" 2>/dev/null | tr -d '"')
            _rc=$?
            [[ ${_rc} -ne 0 ]] && { echo "SNMP_TIMEOUT"; return 1; }
            [[ -z "${_raw}" ]] && { echo "SNMP_NODATA"; return 1; }
            echo "${_raw}"
        }
        _snmp_walk() {
            local -a _cmd=("${SNMPWALK}" -v3 -u "${snmp_user}" -l "${_snmp_sec}" -Oqn -t 5 -r 1)
            [[ -n "${snmp_auth_pass}" ]] && _cmd+=(-a "${snmp_auth_proto}" -A "${snmp_auth_pass}")
            [[ -n "${snmp_priv_pass}" ]] && _cmd+=(-x "${snmp_priv_proto}" -X "${snmp_priv_pass}")
            "${_cmd[@]}" "${fadc_host}:${snmp_port}" "${1}" 2>/dev/null
        }
    else
        _snmp_avail=1
        _snmp_get() {
            local _raw _rc
            _raw=$("${SNMPGET}" -v2c -c "${snmp_community}" -Ovq -t 5 -r 1 \
                "${fadc_host}:${snmp_port}" "${1}" 2>/dev/null | tr -d '"')
            _rc=$?
            [[ ${_rc} -ne 0 ]] && { echo "SNMP_TIMEOUT"; return 1; }
            [[ -z "${_raw}" ]] && { echo "SNMP_NODATA"; return 1; }
            echo "${_raw}"
        }
        _snmp_walk() {
            "${SNMPWALK}" -v2c -c "${snmp_community}" -Oqn -t 5 -r 1 \
                "${fadc_host}:${snmp_port}" "${1}" 2>/dev/null
        }
    fi
fi

# Parse snmpwalk -Oqn output into SOH-separated "col<SOH>idx<SOH>value" lines.
# Expects OID structure: TABLE.entry.COL.IDX  VALUE
_parse_snmp_table() {
    ${AWK} '{
        sp = index($0, " ")
        if (sp == 0) next
        oid = substr($0, 1, sp - 1)
        val = substr($0, sp + 1)
        gsub(/^"/, "", val); gsub(/"$/, "", val)
        if (val ~ /^No [Ss]uch/) next
        n = split(oid, a, ".")
        if (n < 2) next
        col = a[n - 1]
        idx = a[n]
        printf "%s\x01%s\x01%s\n", col, idx, val
    }'
}

_cmp_pct() {
    local _v="${1}" _w="${2}" _c="${3}"
    echo "${_v} ${_w} ${_c}" | ${AWK} '{
        if ($1+0 >= $3+0) print "crit"
        else if ($1+0 >= $2+0) print "warn"
        else print "ok"
    }'
}

_sev_to_status() {
    case "${1}" in
        crit) echo "${status_crit}" ;;
        warn) echo "${status_warn}" ;;
        *)    echo "${status_ok}" ;;
    esac
}

# ---------------------------------------------------------------------------
# Output buffers
# ---------------------------------------------------------------------------
fadc_output=""
fadc_perf=""
_exit_code=0
_snmp_skipped=0
_snmp_unavail_msg=""
_update_exit() { [[ "${1}" -gt "${_exit_code}" ]] && _exit_code="${1}"; }
_today_ts=$(date +%s)
_vfws=" - "

# Single upfront SNMP probe — avoids empty verbose sections and RS false positives
# when creds are configured but device is unreachable or auth fails
if [[ -n "${_snmp_avail}" ]]; then
    _snmp_probe=$(_snmp_get "${_OID_SYSUPTIME}")
    if [[ "${_snmp_probe}" == SNMP_* ]]; then
        _snmp_unavail_msg="SNMP ${_snmp_probe} on ${fadc_host}:${snmp_port}"
        _snmp_avail=""
    fi
fi

# --print-fmg-device-paths: list FortiADC paths from FortiManager and exit
if [[ -n "${print_fmg_device_paths}" ]]; then
    print_fmg_device_paths
    exit 0
fi

# Upfront API probe: GET /api/platform/info works for any admin user and returns
# hostName, firmwareVersion, serialNumber, systemUptime, isSystemAdmin.
_api_ext_avail=""
_api_platform_data=""
if [[ -n "${_api_avail}" ]]; then
    _api_platform_data=$(_fadc_api_get "platform/info")
    _api_ok "${_api_platform_data}" && _api_ext_avail=1
fi
_api_sys_data="${_api_platform_data}"  # alias used in -eSys

# ---------------------------------------------------------------------------
# -eSys: System Info
# ---------------------------------------------------------------------------
if [[ ( -n "${enable_sys}" || -n "${enable_all}" ) && -z "${disable_sys}" ]]; then
    [[ -n "${verbose}" ]] && fadc_output+="System Info:\n---------------------------------------\n"

    _sys_done=""

    # API path: platform/info → hostName, firmwareVersion, serialNumber
    if [[ -n "${_api_ext_avail}" ]]; then
        _sys_done=1
        _sys_hostname=$(echo "${_api_platform_data}" | ${JQ} -r '.payload.hostName // ""'      2>/dev/null)
        _sys_ver=$(echo "${_api_platform_data}"      | ${JQ} -r '.payload.firmwareVersion // ""' 2>/dev/null)
        _sys_serial=$(echo "${_api_platform_data}"   | ${JQ} -r '.payload.serialNumber // ""'   2>/dev/null)
        # Extract model from firmwareVersion prefix: "FortiADC-VM v5.1.0,..." -> "FortiADC-VM"
        _sys_model=$(echo "${_sys_ver}" | sed 's/ v[0-9].*//')
        [[ "${_sys_model}" == "${_sys_ver}" ]] && _sys_model=""
        [[ -z "${_sys_hostname}" ]] && _sys_hostname="${fadc_host}"
        # SNMP supplement: model from MIB (more precise), hostname if API gave none
        if [[ -n "${_snmp_avail}" ]]; then
            if [[ -z "${_sys_model}" ]]; then
                _sm=$(_snmp_get "${_OID_SYS_MODEL}"); [[ "${_sm}" != SNMP_* ]] && _sys_model="${_sm}"
            fi
            if [[ -z "${_sys_hostname}" || "${_sys_hostname}" == "${fadc_host}" ]]; then
                _sn=$(_snmp_get "${_OID_SYSNAME}"); [[ "${_sn}" != SNMP_* && -n "${_sn}" ]] && _sys_hostname="${_sn}"
            fi
        fi

        # DDoS status via SNMP if available
        _ddos_sev="${status_ok}"; _ddos_str=""
        if [[ -n "${_snmp_avail}" ]]; then
            _ddos=$(_snmp_get "${_OID_DDOS_STATUS}")
            if [[ "${_ddos//[^0-9]/}" == "1" ]]; then
                _ddos_sev="${status_warn}"; _ddos_str=" [DDoS active]"; _update_exit 1
            fi
        fi

        _sys_info="${_sys_hostname}"
        [[ -n "${_sys_model}" ]] && _sys_info+=" ${_sys_model}"
        [[ -n "${_sys_ver}" ]] && _sys_info+=" ${_sys_ver}"
        fadc_output+="${status_ok} - System (API):${_vfws}${_sys_info}${_ddos_str}\n"
        if [[ -n "${verbose}" ]]; then
            fadc_output+="\\_ ${status_ok}      Hostname: ${_sys_hostname}\n"
            [[ -n "${_sys_model}" ]]  && fadc_output+="\\_ ${status_ok}      Model:    ${_sys_model}\n"
            [[ -n "${_sys_serial}" ]] && fadc_output+="\\_ ${status_ok}      Serial:   ${_sys_serial}\n"
            [[ -n "${_sys_ver}" ]]    && fadc_output+="\\_ ${status_ok}      Version:  ${_sys_ver}\n"
            [[ -n "${_ddos_str}" ]]   && fadc_output+="\\_ ${_ddos_sev} DDoS:    Attack in progress!\n"
        fi

    # SNMP path
    elif [[ -n "${_snmp_avail}" ]]; then
        _sys_done=1
        _sys_model=$(_snmp_get "${_OID_SYS_MODEL}")
        _sys_serial=$(_snmp_get "${_OID_SYS_SERIAL}")
        _sys_ver=$(_snmp_get "${_OID_SYS_VERSION}")
        _sys_hostname=$(_snmp_get "${_OID_SYSNAME}")

        if [[ "${_sys_model}" == SNMP_* ]]; then
            [[ -n "${enable_sys}" ]] && { fadc_output+="${status_unkn} - System: SNMP ${_sys_model}\n"; _update_exit 3; }
            _sys_done=""
        else
            # DDoS status
            _ddos_sev="${status_ok}"; _ddos_str=""
            _ddos=$(_snmp_get "${_OID_DDOS_STATUS}")
            if [[ "${_ddos//[^0-9]/}" == "1" ]]; then
                _ddos_sev="${status_warn}"; _ddos_str=" [DDoS active]"; _update_exit 1
            fi
            fadc_output+="${status_ok} - System:${_vfws}${_sys_hostname:-${fadc_host}} ${_sys_model} ${_sys_ver}${_ddos_str}\n"
            if [[ -n "${verbose}" ]]; then
                fadc_output+="\\_ ${status_ok} Hostname: ${_sys_hostname:-${fadc_host}}\n"
                fadc_output+="\\_ ${status_ok} Model:    ${_sys_model}\n"
                fadc_output+="\\_ ${status_ok} Serial:   ${_sys_serial}\n"
                fadc_output+="\\_ ${status_ok} Version:  ${_sys_ver}\n"
                [[ -n "${_ddos_str}" ]] && fadc_output+="\\_ ${_ddos_sev} DDoS:     Attack in progress!\n"
            fi
        fi

    # Regular API fallback (no apiadmin, but basic API works): just confirm reachability
    elif [[ -n "${_api_avail}" ]]; then
        _sys_done=1
        _sr=$(_fadc_api_get "system_interface" "vdom=${fadc_vdom}")
        if _api_ok "${_sr}"; then
            fadc_output+="${status_ok} - System:${_vfws}${fadc_host} FortiADC (API reachable; apiadmin needed for full info)\n"
        else
            _sys_done=""
        fi
    fi

    if [[ -z "${_sys_done}" ]]; then
        [[ -n "${enable_sys}" ]] && { fadc_output+="${status_unkn} - System: API or SNMP credentials required\n"; _update_exit 3; }
    fi

    [[ -n "${verbose}" ]] && fadc_output+="---------------------------------------\n\n"
fi

# ---------------------------------------------------------------------------
# -eRes: Resource Usage (SNMP)
# ---------------------------------------------------------------------------
if [[ ( -n "${enable_res}" || -n "${enable_all}" ) && -z "${disable_res}" ]]; then
    _res_done=""

    if [[ -n "${_snmp_avail}" ]]; then
        _res_done=1
        [[ -n "${verbose}" ]] && fadc_output+="System Resources:\n---------------------------------------\n"

        _cpu=$(_snmp_get "${_OID_SYS_CPU}")
        _mem=$(_snmp_get "${_OID_SYS_MEM}")
        _disk=$(_snmp_get "${_OID_SYS_LOGDISK}")
        _load=$(_snmp_get "${_OID_SYS_LOAD}")

        if [[ "${_cpu}" == SNMP_* ]]; then
            [[ -n "${enable_res}" ]] && { fadc_output+="${status_unkn} - Resources: SNMP ${_cpu}\n"; _update_exit 3; }
        else
            _cpu="${_cpu//[^0-9]/}"; _mem="${_mem//[^0-9]/}"; _disk="${_disk//[^0-9]/}"
            _cpu_sev=$(_cmp_pct "${_cpu}" "${warn_cpu}" "${crit_cpu}")
            _mem_sev=$(_cmp_pct "${_mem}" "${warn_mem}" "${crit_mem}")
            _disk_sev=$(_cmp_pct "${_disk}" "${warn_disk}" "${crit_disk}")

            _res_sev="ok"
            [[ "${_cpu_sev}"  == "warn" || "${_mem_sev}"  == "warn" || "${_disk_sev}"  == "warn" ]] && _res_sev="warn"
            [[ "${_cpu_sev}"  == "crit" || "${_mem_sev}"  == "crit" || "${_disk_sev}"  == "crit" ]] && _res_sev="crit"
            _res_st=$(_sev_to_status "${_res_sev}")
            [[ "${_res_sev}" == "crit" ]] && _update_exit 2
            [[ "${_res_sev}" == "warn" ]] && _update_exit 1

            fadc_output+="${_res_st} - Resources:${_vfws}CPU ${_cpu}%  Mem ${_mem}%  LogDisk ${_disk}%  Load ${_load}\n"
            if [[ -n "${verbose}" ]]; then
                fadc_output+="\\_ $(_sev_to_status "${_cpu_sev}")  CPU:      ${_cpu}% (warn=${warn_cpu}% crit=${crit_cpu}%)\n"
                fadc_output+="\\_ $(_sev_to_status "${_mem_sev}")  Memory:   ${_mem}% (warn=${warn_mem}% crit=${crit_mem}%)\n"
                fadc_output+="\\_ $(_sev_to_status "${_disk_sev}")  LogDisk:  ${_disk}% (warn=${warn_disk}% crit=${crit_disk}%)\n"
                fadc_output+="\\_ ${status_ok}  Load:     ${_load}\n"

                # Per-CPU usage detail
                declare -A _cpu_usg_name _cpu_usg_1m _cpu_usg_5m
                while IFS=$'\x01' read -r _col _idx _val; do
                    case "${_col}" in
                        2) _cpu_usg_name["${_idx}"]="${_val}" ;;
                        4) _cpu_usg_1m["${_idx}"]="${_val}" ;;
                        5) _cpu_usg_5m["${_idx}"]="${_val}" ;;
                    esac
                done < <(_snmp_walk "${_OID_CPU_USAGE_TABLE}" | _parse_snmp_table)
                for _cidx in $(echo "${!_cpu_usg_name[@]}" | tr ' ' '\n' | sort -n); do
                    _cun="${_cpu_usg_name[${_cidx}]}"
                    _cu1="${_cpu_usg_1m[${_cidx}]:-0}"
                    _cu5="${_cpu_usg_5m[${_cidx}]:-0}"
                    fadc_output+="\\_ ${status_ok}  CPU ${_cun}: 1min=${_cu1}% 5min=${_cu5}%\n"
                    [[ -z "${no_perfdata}" ]] && fadc_perf+="cpu_${_cun//[^a-zA-Z0-9_]/_}_1min=${_cu1}%;${warn_cpu};${crit_cpu};0;100 "
                done
                unset _cpu_usg_name _cpu_usg_1m _cpu_usg_5m
            fi
            [[ -z "${no_perfdata}" ]] && \
                fadc_perf+="cpu=${_cpu}%;${warn_cpu};${crit_cpu};0;100 mem=${_mem}%;${warn_mem};${crit_mem};0;100 logdisk=${_disk}%;${warn_disk};${crit_disk};0;100 "
        fi

        [[ -n "${verbose}" ]] && fadc_output+="---------------------------------------\n\n"
    fi

    if [[ -z "${_res_done}" ]]; then
        if [[ -n "${enable_res}" ]]; then
            fadc_output+="${status_unkn} - Resources: ${_snmp_unavail_msg:-SNMP credentials required (-SC or -u/-l/-a/-x)}\n"
            _update_exit 3
        elif [[ -n "${_snmp_unavail_msg}" ]]; then
            fadc_output+="${status_unkn} - Resources: ${_snmp_unavail_msg}\n"
            _update_exit 3
        else
            (( _snmp_skipped++ ))
        fi
    fi
fi

# ---------------------------------------------------------------------------
# -eHA: High Availability (API primary, SNMP fallback)
# ---------------------------------------------------------------------------
_ha_mode_from_str() {
    # Normalize API mode strings → display string; integers handled by caller
    case "${1,,}" in
        standalone|1)         echo "Standalone" ;;
        active-passive|activepassive|2)  echo "Active-Passive" ;;
        active-active|activeactive|3)    echo "Active-Active" ;;
        *vrrp*|4)             echo "Active-Active-VRRP" ;;
        *)                    echo "${1}" ;;
    esac
}

if [[ ( -n "${enable_ha}" || -n "${enable_all}" ) && -z "${disable_ha}" ]]; then
    _ha_done=""

    if [[ -n "${_api_ext_avail}" ]]; then
        _ha_resp=$(_fadc_api_get "system_ha/brief_status" "vdom=${fadc_vdom}")
        if _api_ok "${_ha_resp}"; then
            _ha_done=1
            [[ -n "${verbose}" ]] && fadc_output+="High Availability:\n---------------------------------------\n"
            _ha_mode_str=$(_ha_mode_from_str "$(echo "${_ha_resp}" | ${JQ} -r '(try (.payload[0] // .payload)) | (.mode // .ha_mode // .config_mode // ."ha-mode" // "")' 2>/dev/null)")
            _ha_state=$(echo "${_ha_resp}"    | ${JQ} -r '(try (.payload[0] // .payload)) | (.state // .ha_state // .current_state // ."ha-state" // "unknown")' 2>/dev/null)
            _ha_peers_n=$(echo "${_ha_resp}"  | ${JQ} -r '(try (.payload[0] // .payload)) | (.peer_count // ."peer-count" // .peers // 0)' 2>/dev/null)
            _ha_peers_n="${_ha_peers_n//[^0-9]/}"; _ha_peers_n="${_ha_peers_n:-0}"

            [[ "${_ha_mode_str,,}" == "standalone" || -z "${_ha_mode_str}" ]] && \
                fadc_output+="${status_ok} - HA (API):${_vfws}${_ha_mode_str:-Standalone}\n" || \
                fadc_output+="${status_ok} - HA (API):${_vfws}${_ha_mode_str} (${_ha_state}, ${_ha_peers_n} peer(s))\n"
            if [[ -n "${verbose}" && -n "${_ha_mode_str}" && "${_ha_mode_str,,}" != "standalone" ]]; then
                fadc_output+="\\_ ${status_ok} Mode:  ${_ha_mode_str}\n"
                fadc_output+="\\_ ${status_ok} State: ${_ha_state}\n"
                fadc_output+="\\_ ${status_ok} Peers: ${_ha_peers_n}\n"
            fi
            [[ -n "${verbose}" ]] && fadc_output+="---------------------------------------\n\n"
        fi
    fi

    if [[ -z "${_ha_done}" && -n "${_snmp_avail}" ]]; then
        _ha_done=1
        [[ -n "${verbose}" ]] && fadc_output+="High Availability:\n---------------------------------------\n"

        _ha_mode=$(_snmp_get "${_OID_HA_MODE}")
        _ha_state=$(_snmp_get "${_OID_HA_CURSTATE}")
        _ha_peers=$(_snmp_get "${_OID_HA_PEER_COUNT}")
        _ha_time=$(_snmp_get "${_OID_HA_CHANGED_TIME}")
        _ha_reason=$(_snmp_get "${_OID_HA_CHANGED_REASON}")

        if [[ "${_ha_mode}" == SNMP_* ]]; then
            [[ -n "${enable_ha}" ]] && { fadc_output+="${status_unkn} - HA: SNMP ${_ha_mode}\n"; _update_exit 3; }
            _ha_done=""
        else
            _ha_mode_n="${_ha_mode//[^0-9]/}"
            case "${_ha_mode_n}" in
                1) _ha_mode_str="Standalone" ;;
                2) _ha_mode_str="Active-Passive" ;;
                3) _ha_mode_str="Active-Active" ;;
                4) _ha_mode_str="Active-Active-VRRP" ;;
                *) _ha_mode_str="Mode ${_ha_mode}" ;;
            esac

            _ha_peers_n="${_ha_peers//[^0-9]/}"
            _ha_peers_n="${_ha_peers_n:-0}"

            if [[ "${_ha_mode_n}" -gt 1 ]]; then
                fadc_output+="${status_ok} - HA:${_vfws}${_ha_mode_str} (${_ha_state:-unknown}, ${_ha_peers_n} peer(s))\n"
            else
                fadc_output+="${status_ok} - HA:${_vfws}${_ha_mode_str}\n"
            fi

            if [[ -n "${verbose}" && "${_ha_mode_n}" -gt 1 ]]; then
                fadc_output+="\\_ ${status_ok} Mode:    ${_ha_mode_str}\n"
                fadc_output+="\\_ ${status_ok} State:   ${_ha_state:-unknown}\n"
                fadc_output+="\\_ ${status_ok} Peers:   ${_ha_peers_n}\n"
                if [[ -n "${_ha_time}" && "${_ha_time}" != SNMP_* ]]; then
                    fadc_output+="\\_ ${status_ok} Changed: ${_ha_time} (${_ha_reason})\n"
                fi

                declare -A _peer_serial _peer_status _peer_ip
                while IFS=$'\x01' read -r _col _idx _val; do
                    case "${_col}" in
                        2) _peer_serial["${_idx}"]="${_val}" ;;
                        3) _peer_status["${_idx}"]="${_val}" ;;
                        5) _peer_ip["${_idx}"]="${_val}" ;;
                    esac
                done < <(_snmp_walk "${_OID_HA_PEER_TABLE}" | _parse_snmp_table)

                for _pidx in $(echo "${!_peer_serial[@]}" | tr ' ' '\n' | sort -n); do
                    _ps="${_peer_status[${_pidx}]:-unknown}"
                    _pip="${_peer_ip[${_pidx}]:+ (${_peer_ip[${_pidx}]})}"
                    fadc_output+="\\_ ${status_ok} Peer ${_pidx}:  ${_peer_serial[${_pidx}]}${_pip} - ${_ps}\n"
                done
                unset _peer_serial _peer_status _peer_ip
            fi
        fi
        [[ -n "${verbose}" ]] && fadc_output+="---------------------------------------\n\n"
    fi

    if [[ -z "${_ha_done}" ]]; then
        if [[ -n "${enable_ha}" ]]; then
            [[ -n "${verbose}" ]] && fadc_output+="High Availability:\n---------------------------------------\n"
            fadc_output+="${status_unkn} - HA: ${_snmp_unavail_msg:-API (apiadmin required) or SNMP credentials (-SC/-u) needed}\n"
            [[ -n "${verbose}" ]] && fadc_output+="---------------------------------------\n\n"
            _update_exit 3
        elif [[ -n "${verbose}" && -n "${_snmp_unavail_msg}" ]]; then
            fadc_output+="High Availability:\n---------------------------------------\n"
            fadc_output+="${status_unkn} - HA: ${_snmp_unavail_msg}\n"
            fadc_output+="---------------------------------------\n\n"
            _update_exit 3
        else
            (( _snmp_skipped++ ))
        fi
    fi
fi

# ---------------------------------------------------------------------------
# -eVS: Virtual Servers (API primary, SNMP fallback)
# ---------------------------------------------------------------------------
if [[ ( -n "${enable_vs}" || -n "${enable_all}" ) && -z "${disable_vs}" ]]; then
    _vs_done=""

    # SNMP path (live health data; API config endpoint has no health fields)
    if [[ -z "${_vs_done}" && -n "${_snmp_avail}" ]]; then
        _vs_done=1
        [[ -n "${verbose}" ]] && fadc_output+="Virtual Servers:\n---------------------------------------\n"

        declare -A _vs_name _vs_status _vs_health _vs_newconn _vs_concurrent _vs_tput
        while IFS=$'\x01' read -r _col _idx _val; do
            case "${_col}" in
                2) _vs_name["${_idx}"]="${_val}" ;;
                3) _vs_status["${_idx}"]="${_val}" ;;
                4) _vs_health["${_idx}"]="${_val}" ;;
                5) _vs_newconn["${_idx}"]="${_val}" ;;
                6) _vs_concurrent["${_idx}"]="${_val}" ;;
                7) _vs_tput["${_idx}"]="${_val}" ;;
            esac
        done < <(_snmp_walk "${_OID_VS_TABLE}" | _parse_snmp_table)

        _vs_total=${#_vs_name[@]}
        _vs_down=0; _vs_partial=0

        if [[ "${_vs_total}" -eq 0 ]]; then
            _snmp_probe=$(_snmp_get "${_OID_SYSUPTIME}")
            if [[ "${_snmp_probe}" == SNMP_* ]]; then
                [[ -n "${enable_vs}" ]] && { fadc_output+="${status_unkn} - Virtual Servers: SNMP ${_snmp_probe}\n"; _update_exit 3; }
            else
                fadc_output+="${status_ok} - Virtual Servers: No virtual servers configured\n"
            fi
        else
            declare -a _vs_detail_lines
            for _idx in $(echo "${!_vs_name[@]}" | tr ' ' '\n' | sort -n); do
                _vn="${_vs_name[${_idx}]}"
                _vh="${_vs_health[${_idx}],,}"
                _vs_st_flag="${_vs_status[${_idx}],,}"
                _conc="${_vs_concurrent[${_idx}]:-0}"
                _newc="${_vs_newconn[${_idx}]:-0}"
                _vtp="${_vs_tput[${_idx}]:-0}"

                if [[ "${_vh}" == "down" || "${_vh}" == "0" ]]; then
                    (( _vs_down++ ))
                    _vl_sev="${status_crit}"
                elif [[ "${_vh}" == "partial" ]]; then
                    (( _vs_partial++ ))
                    _vl_sev="${status_warn}"
                else
                    _vl_sev="${status_ok}"
                fi
                _vs_detail_lines+=("\\_ ${_vl_sev} ${_vn}: health=${_vh} status=${_vs_st_flag} conns=${_conc} new=${_newc}/s tput=${_vtp}kbps\n")
            done

            _vs_up=$(( _vs_total - _vs_down ))
            if (( crit_vs_down > 0 && _vs_down >= crit_vs_down )); then
                _vs_sev="${status_crit}"; _update_exit 2
            elif (( warn_vs_down > 0 && _vs_down >= warn_vs_down )); then
                _vs_sev="${status_warn}"; _update_exit 1
            elif [[ "${_vs_partial}" -gt 0 ]]; then
                _vs_sev="${status_warn}"; _update_exit 1
            else
                _vs_sev="${status_ok}"
            fi

            _vs_summary="${_vs_sev} - Virtual Servers:${_vfws}${_vs_up}/${_vs_total} up"
            [[ "${_vs_down}" -gt 0 ]] && _vs_summary+=", ${_vs_down} down"
            [[ "${_vs_partial}" -gt 0 ]] && _vs_summary+=", ${_vs_partial} partial"
            fadc_output+="${_vs_summary}\n"
            [[ -n "${verbose}" ]] && for _l in "${_vs_detail_lines[@]}"; do fadc_output+="${_l}"; done

            [[ -z "${no_perfdata}" ]] && fadc_perf+="vs_up=${_vs_up} vs_down=${_vs_down} vs_partial=${_vs_partial} "
            unset _vs_detail_lines
        fi
        unset _vs_name _vs_status _vs_health _vs_newconn _vs_concurrent _vs_tput

        [[ -n "${verbose}" ]] && fadc_output+="---------------------------------------\n\n"
    fi

    # API config path (shows VS configuration when SNMP unavailable)
    if [[ -z "${_vs_done}" && -n "${_api_ext_avail}" ]]; then
        _vs_resp=$(_fadc_api_get "load_balance_virtual_server")
        if _api_ok "${_vs_resp}"; then
            _vs_total=0; _vs_avail_ok=0; _vs_avail_warn=0; _vs_avail_crit=0
            declare -a _vs_cfg_lines
            while IFS=$'\x01' read -r _vname _vaddr _vport _vpool _vstatus _vavail; do
                (( _vs_total++ ))
                _vavail_up="${_vavail^^}"
                if [[ "${_vstatus,,}" == "disable" ]]; then
                    _vl_sev="${status_warn}"; (( _vs_avail_warn++ ))
                elif [[ "${_vavail_up}" == "DOWN" ]]; then
                    _vl_sev="${status_crit}"; (( _vs_avail_crit++ ))
                elif [[ "${_vavail_up}" == "PARTIAL" ]]; then
                    _vl_sev="${status_warn}"; (( _vs_avail_warn++ ))
                else
                    _vl_sev="${status_ok}"; (( _vs_avail_ok++ ))
                fi
                _vs_cfg_lines+=("\\_ ${_vl_sev} ${_vname}: ${_vaddr}:${_vport} pool=${_vpool} status=${_vstatus}${_vavail:+ avail=${_vavail}}\n")
            done < <(echo "${_vs_resp}" | ${JQ} -r '
                (try (.payload // []))[] |
                [(.mkey // "?"), (.address // "?"), (.port // "?"), (.pool // "?"),
                 (.status // "unknown"), (.availability // "")]
                | join("\u0001")
            ' 2>/dev/null)
            if [[ "${_vs_total}" -gt 0 ]]; then
                _vs_done=1
                [[ "${_vs_avail_crit}" -ge "${crit_vs_down}" ]] && _update_exit 2
                [[ "${_vs_avail_warn}" -ge "${warn_vs_down}" ]] && _update_exit 1
                if [[ "${_vs_avail_crit}" -gt 0 ]]; then _vs_sum_st="${status_crit}"
                elif [[ "${_vs_avail_warn}" -gt 0 ]]; then _vs_sum_st="${status_warn}"
                else _vs_sum_st="${status_ok}"; fi
                [[ -n "${verbose}" ]] && fadc_output+="Virtual Servers:\n---------------------------------------\n"
                fadc_output+="${_vs_sum_st} - Virtual Servers: ${_vs_total} total${_vs_avail_ok:+, ${_vs_avail_ok} healthy}${_vs_avail_warn:+, ${_vs_avail_warn} warn}${_vs_avail_crit:+, ${_vs_avail_crit} down}\n"
                [[ -n "${verbose}" ]] && for _l in "${_vs_cfg_lines[@]}"; do fadc_output+="${_l}"; done
                [[ -n "${verbose}" ]] && fadc_output+="---------------------------------------\n\n"
                [[ -z "${no_perfdata}" ]] && fadc_perf+="vs_total=${_vs_total} vs_healthy=${_vs_avail_ok} vs_warn=${_vs_avail_warn} vs_down=${_vs_avail_crit} "
            else
                _vs_done=1
                [[ -n "${verbose}" ]] && fadc_output+="Virtual Servers:\n---------------------------------------\n"
                fadc_output+="${status_ok} - Virtual Servers: No virtual servers configured\n"
                [[ -n "${verbose}" ]] && fadc_output+="---------------------------------------\n\n"
            fi
            unset _vs_cfg_lines
        fi
    fi

    if [[ -z "${_vs_done}" ]]; then
        if [[ -n "${enable_vs}" ]]; then
            [[ -n "${verbose}" ]] && fadc_output+="Virtual Servers:\n---------------------------------------\n"
            fadc_output+="${status_unkn} - Virtual Servers: ${_snmp_unavail_msg:-SNMP or API credentials required}\n"
            [[ -n "${verbose}" ]] && fadc_output+="---------------------------------------\n\n"
            _update_exit 3
        elif [[ -n "${verbose}" && -n "${_snmp_unavail_msg}" ]]; then
            fadc_output+="Virtual Servers:\n---------------------------------------\n"
            fadc_output+="${status_unkn} - Virtual Servers: ${_snmp_unavail_msg}\n"
            fadc_output+="---------------------------------------\n\n"
            _update_exit 3
        else
            (( _snmp_skipped++ ))
        fi
    fi
fi

# ---------------------------------------------------------------------------
# -eRS: Real Servers / Pool Members (API primary, SNMP fallback)
# ---------------------------------------------------------------------------
if [[ ( -n "${enable_rs}" || -n "${enable_all}" ) && -z "${disable_rs}" ]]; then
    _rs_done=""

    # SNMP path (live health data; API config endpoint has no health fields)
    if [[ -z "${_rs_done}" && -n "${_snmp_avail}" ]]; then
        _rs_done=1
        [[ -n "${verbose}" ]] && fadc_output+="Real Servers (Pool Members):\n---------------------------------------\n"

        declare -A _rs_pool _rs_status _rs_health _rs_name _rs_objst
        while IFS=$'\x01' read -r _col _idx _val; do
            case "${_col}" in
                2) _rs_pool["${_idx}"]="${_val}" ;;
                3) _rs_status["${_idx}"]="${_val}" ;;
                4) _rs_health["${_idx}"]="${_val}" ;;
                6) _rs_name["${_idx}"]="${_val}" ;;
                7) _rs_objst["${_idx}"]="${_val}" ;;
            esac
        done < <(_snmp_walk "${_OID_RS_TABLE}" | _parse_snmp_table)

        _rs_total=${#_rs_pool[@]}
        _rs_down=0

        if [[ "${_rs_total}" -eq 0 ]]; then
            fadc_output+="${status_ok} - Real Servers: No pool members configured\n"
        else
            declare -a _rs_detail_lines
            for _idx in $(echo "${!_rs_pool[@]}" | tr ' ' '\n' | sort -n); do
                _rpool="${_rs_pool[${_idx}]}"
                _rname="${_rs_name[${_idx}]}"
                _rh="${_rs_health[${_idx}],,}"
                _rst="${_rs_status[${_idx}],,}"

                _robj="${_rs_objst[${_idx}]:-}"
                if [[ "${_rh}" == "down" || "${_rh}" == "0" ]]; then
                    (( _rs_down++ ))
                    _rl_sev="${status_crit}"
                else
                    _rl_sev="${status_ok}"
                fi
                _robj_str=""
                [[ -n "${_robj}" ]] && _robj_str=" obj=${_robj}"
                _rs_detail_lines+=("\\_ ${_rl_sev} ${_rpool}/${_rname}: health=${_rh} status=${_rst}${_robj_str}\n")
            done

            _rs_up=$(( _rs_total - _rs_down ))
            if (( crit_rs_down > 0 && _rs_down >= crit_rs_down )); then
                _rs_sev="${status_crit}"; _update_exit 2
            elif (( warn_rs_down > 0 && _rs_down >= warn_rs_down )); then
                _rs_sev="${status_warn}"; _update_exit 1
            else
                _rs_sev="${status_ok}"
            fi

            _rs_summary="${_rs_sev} - Real Servers:${_vfws}${_rs_up}/${_rs_total} up"
            [[ "${_rs_down}" -gt 0 ]] && _rs_summary+=", ${_rs_down} down"
            fadc_output+="${_rs_summary}\n"
            [[ -n "${verbose}" ]] && for _l in "${_rs_detail_lines[@]}"; do fadc_output+="${_l}"; done

            [[ -z "${no_perfdata}" ]] && fadc_perf+="rs_up=${_rs_up} rs_down=${_rs_down} "
            unset _rs_detail_lines
        fi
        unset _rs_pool _rs_status _rs_health _rs_name _rs_objst

        [[ -n "${verbose}" ]] && fadc_output+="---------------------------------------\n\n"
    fi

    # API config path (shows RS configuration when SNMP unavailable)
    if [[ -z "${_rs_done}" && -n "${_api_ext_avail}" ]]; then
        _rs_resp=$(_fadc_api_get "load_balance_real_server")
        if _api_ok "${_rs_resp}"; then
            _rs_total=0
            declare -a _rs_cfg_lines
            while IFS=$'\x01' read -r _rname _raddr _rstatus; do
                (( _rs_total++ ))
                if [[ "${_rstatus,,}" == "disable" ]]; then
                    _rl_sev="${status_warn}"; _update_exit 1
                else
                    _rl_sev="${status_ok}"
                fi
                _rs_cfg_lines+=("\\_ ${_rl_sev} ${_rname}: address=${_raddr} status=${_rstatus}\n")
            done < <(echo "${_rs_resp}" | ${JQ} -r '
                (try (.payload // []))[] |
                [(.mkey // "?"), (.address // .addr // "?"), (.status // "unknown")]
                | join("")
            ' 2>/dev/null)
            if [[ "${_rs_total}" -gt 0 ]]; then
                _rs_done=1
                [[ -n "${verbose}" ]] && fadc_output+="Real Servers:\n---------------------------------------\n"
                fadc_output+="${status_ok} - Real Servers: ${_rs_total} configured (config view, no live health)\n"
                [[ -n "${verbose}" ]] && for _l in "${_rs_cfg_lines[@]}"; do fadc_output+="${_l}"; done
                [[ -n "${verbose}" ]] && fadc_output+="---------------------------------------\n\n"
                [[ -z "${no_perfdata}" ]] && fadc_perf+="rs_configured=${_rs_total} "
            else
                _rs_done=1
                [[ -n "${verbose}" ]] && fadc_output+="Real Servers:\n---------------------------------------\n"
                fadc_output+="${status_ok} - Real Servers: No real servers configured\n"
                [[ -n "${verbose}" ]] && fadc_output+="---------------------------------------\n\n"
            fi
            unset _rs_cfg_lines
        fi
    fi

    if [[ -z "${_rs_done}" ]]; then
        if [[ -n "${enable_rs}" ]]; then
            [[ -n "${verbose}" ]] && fadc_output+="Real Servers:\n---------------------------------------\n"
            fadc_output+="${status_unkn} - Real Servers: ${_snmp_unavail_msg:-SNMP or API credentials required}\n"
            [[ -n "${verbose}" ]] && fadc_output+="---------------------------------------\n\n"
            _update_exit 3
        elif [[ -n "${verbose}" && -n "${_snmp_unavail_msg}" ]]; then
            fadc_output+="Real Servers:\n---------------------------------------\n"
            fadc_output+="${status_unkn} - Real Servers: ${_snmp_unavail_msg}\n"
            fadc_output+="---------------------------------------\n\n"
            _update_exit 3
        else
            (( _snmp_skipped++ ))
        fi
    fi
fi

# ---------------------------------------------------------------------------
# -eSLB: Server Load Balance Statistics (SNMP)
# ---------------------------------------------------------------------------
if [[ ( -n "${enable_slb}" || -n "${enable_all}" ) && -z "${disable_slb}" ]]; then
    if [[ -n "${_snmp_avail}" ]]; then
        [[ -n "${verbose}" ]] && fadc_output+="SLB Statistics:\n---------------------------------------\n"

        _slb_cps=$(_snmp_get "${_OID_SLB_CPS}")
        _slb_rps=$(_snmp_get "${_OID_SLB_RPS}")
        _slb_sslcps=$(_snmp_get "${_OID_SLB_SSL_CPS}")
        _slb_sslrps=$(_snmp_get "${_OID_SLB_SSL_RPS}")
        _slb_tput=$(_snmp_get "${_OID_SLB_THROUGHPUT}")
        _slb_ssl_tput=$(_snmp_get "${_OID_SLB_SSL_THROUGHPUT}")
        _slb_conns=$(_snmp_get "${_OID_SLB_CONNS}")
        _slb_sslsess=$(_snmp_get "${_OID_SLB_SSL_SESS}")

        if [[ "${_slb_cps}" == SNMP_* ]]; then
            [[ -n "${enable_slb}" ]] && { fadc_output+="${status_unkn} - SLB: SNMP ${_slb_cps}\n"; _update_exit 3; }
        else
            _slb_cps="${_slb_cps//[^0-9]/}";       _slb_rps="${_slb_rps//[^0-9]/}"
            _slb_conns="${_slb_conns//[^0-9]/}";   _slb_tput="${_slb_tput//[^0-9]/}"
            _slb_sslcps="${_slb_sslcps//[^0-9]/}"; _slb_sslsess="${_slb_sslsess//[^0-9]/}"
            _slb_ssl_tput="${_slb_ssl_tput//[^0-9]/}"

            _slb_sev="ok"
            if (( crit_cps > 0 && _slb_cps >= crit_cps )); then _slb_sev="crit"
            elif (( warn_cps > 0 && _slb_cps >= warn_cps )); then _slb_sev="warn"; fi
            if (( crit_conns > 0 && _slb_conns >= crit_conns )); then _slb_sev="crit"
            elif (( warn_conns > 0 && _slb_conns >= warn_conns )) && [[ "${_slb_sev}" != "crit" ]]; then _slb_sev="warn"; fi

            _slb_st=$(_sev_to_status "${_slb_sev}")
            [[ "${_slb_sev}" == "crit" ]] && _update_exit 2
            [[ "${_slb_sev}" == "warn" ]] && _update_exit 1

            fadc_output+="${_slb_st} - SLB:${_vfws}CPS ${_slb_cps}/s  RPS ${_slb_rps}/s  Conns ${_slb_conns}\n"
            if [[ -n "${verbose}" ]]; then
                fadc_output+="\\_ ${status_ok} CPS (total):       ${_slb_cps}/s\n"
                fadc_output+="\\_ ${status_ok} RPS (total):       ${_slb_rps}/s\n"
                fadc_output+="\\_ ${status_ok} CPS (SSL):         ${_slb_sslcps}/s\n"
                fadc_output+="\\_ ${status_ok} RPS (SSL):         ${_slb_sslrps:-0}/s\n"
                fadc_output+="\\_ ${status_ok} Throughput:        ${_slb_tput} kbps\n"
                fadc_output+="\\_ ${status_ok} SSL Throughput:    ${_slb_ssl_tput:-0} kbps\n"
                fadc_output+="\\_ ${status_ok} Concurrent conns:  ${_slb_conns}\n"
                fadc_output+="\\_ ${status_ok} SSL sessions:      ${_slb_sslsess}\n"
            fi
            if [[ -z "${no_perfdata}" ]]; then
                fadc_perf+="slb_cps=${_slb_cps}"
                (( warn_cps > 0 )) && fadc_perf+=";${warn_cps};${crit_cps}" || fadc_perf+=";;";
                fadc_perf+=" slb_rps=${_slb_rps} slb_ssl_cps=${_slb_sslcps} "
                fadc_perf+="slb_conns=${_slb_conns}"
                (( warn_conns > 0 )) && fadc_perf+=";${warn_conns};${crit_conns}" || fadc_perf+=";;";
                fadc_perf+=" slb_tput_kbps=${_slb_tput} slb_ssl_tput_kbps=${_slb_ssl_tput:-0} "
            fi
        fi

        [[ -n "${verbose}" ]] && fadc_output+="---------------------------------------\n\n"
    elif [[ -n "${enable_slb}" ]]; then
        [[ -n "${verbose}" ]] && fadc_output+="SLB Statistics:\n---------------------------------------\n"
        fadc_output+="${status_unkn} - SLB: ${_snmp_unavail_msg:-SNMP credentials required (-SC or -u)}\n"
        [[ -n "${verbose}" ]] && fadc_output+="---------------------------------------\n\n"
        _update_exit 3
    else
        if [[ -n "${verbose}" && -n "${_snmp_unavail_msg}" ]]; then
            fadc_output+="SLB Statistics:\n---------------------------------------\n"
            fadc_output+="${status_unkn} - SLB: ${_snmp_unavail_msg}\n"
            fadc_output+="---------------------------------------\n\n"
            _update_exit 3
        else
            (( _snmp_skipped++ ))
        fi
    fi
fi

# ---------------------------------------------------------------------------
# -eHW: Hardware Health (SNMP: fadcCPUTable, fadcPSUTable, fadcDeviceTempTable,
#        fadcDeviceFanTable, fadcDiskState)
# ---------------------------------------------------------------------------
if [[ ( -n "${enable_hw}" || -n "${enable_all}" ) && -z "${disable_hw}" ]]; then
    if [[ -n "${_snmp_avail}" ]]; then
        [[ -n "${verbose}" ]] && fadc_output+="Hardware Health:\n---------------------------------------\n"

        _hw_sev="ok"
        _hw_perf=""
        declare -a _hw_crit_lines _hw_warn_lines _hw_ok_lines

        # CPU temperatures
        declare -A _cpu_name _cpu_temp
        while IFS=$'\x01' read -r _col _idx _val; do
            case "${_col}" in
                2) _cpu_name["${_idx}"]="${_val}" ;;
                3) _cpu_temp["${_idx}"]="${_val}" ;;
            esac
        done < <(_snmp_walk "${_OID_CPU_TEMP_TABLE}" | _parse_snmp_table)

        for _idx in $(echo "${!_cpu_name[@]}" | tr ' ' '\n' | sort -n); do
            _cn="${_cpu_name[${_idx}]}"
            _ct="${_cpu_temp[${_idx}]//[^0-9]/}"
            [[ -z "${_ct}" ]] && continue
            [[ -z "${no_perfdata}" ]] && _hw_perf+="cpu_temp_${_cn//[^a-zA-Z0-9_]/_}=${_ct};${warn_temp};${crit_temp};0; "
            _ct_sev=$(_cmp_pct "${_ct}" "${warn_temp}" "${crit_temp}")
            _ct_st=$(_sev_to_status "${_ct_sev}")
            if [[ "${_ct_sev}" == "crit" ]]; then
                _hw_sev="crit"
                _hw_crit_lines+=("\\_ ${_ct_st} CPU ${_cn}: ${_ct}°C (warn=${warn_temp} crit=${crit_temp})\n")
            elif [[ "${_ct_sev}" == "warn" ]]; then
                [[ "${_hw_sev}" != "crit" ]] && _hw_sev="warn"
                _hw_warn_lines+=("\\_ ${_ct_st} CPU ${_cn}: ${_ct}°C (warn=${warn_temp} crit=${crit_temp})\n")
            else
                _hw_ok_lines+=("\\_ ${_ct_st} CPU ${_cn}: ${_ct}°C\n")
            fi
        done
        unset _cpu_name _cpu_temp

        # PSU status (temp, fan, overall)
        declare -A _psu_name _psu_temp _psu_fanspd _psu_fanstat _psu_status
        while IFS=$'\x01' read -r _col _idx _val; do
            case "${_col}" in
                2) _psu_name["${_idx}"]="${_val}" ;;
                3) _psu_temp["${_idx}"]="${_val}" ;;
                4) _psu_fanspd["${_idx}"]="${_val}" ;;
                5) _psu_fanstat["${_idx}"]="${_val}" ;;
                7) _psu_status["${_idx}"]="${_val}" ;;
            esac
        done < <(_snmp_walk "${_OID_PSU_TABLE}" | _parse_snmp_table)

        for _idx in $(echo "${!_psu_name[@]}" | tr ' ' '\n' | sort -n); do
            _pn="${_psu_name[${_idx}]}"
            _pt="${_psu_temp[${_idx}]//[^0-9]/}"
            _pfs="${_psu_fanspd[${_idx}]:-N/A}"
            _pfst="${_psu_fanstat[${_idx}]:-N/A}"
            _pst="${_psu_status[${_idx}]:-unknown}"
            _p_sev="ok"
            # PSU overall status: Error = CRIT
            [[ "${_pst,,}" == "error" ]] && _p_sev="crit"
            # PSU fan status: not Good and not N/A = CRIT (N/A means no sensor)
            if [[ "${_pfst,,}" != "good" && "${_pfst,,}" != "n/a" && -n "${_pfst}" ]]; then
                _p_sev="crit"
            fi
            # PSU temp vs threshold
            if [[ -n "${_pt}" ]]; then
                _pt_sev=$(_cmp_pct "${_pt}" "${warn_temp}" "${crit_temp}")
                [[ "${_pt_sev}" == "crit" ]] && _p_sev="crit"
                [[ "${_pt_sev}" == "warn" && "${_p_sev}" == "ok" ]] && _p_sev="warn"
            fi
            _p_st=$(_sev_to_status "${_p_sev}")
            [[ -z "${no_perfdata}" && -n "${_pt}" ]] && _hw_perf+="psu_temp_${_pn//[^a-zA-Z0-9_]/_}=${_pt};${warn_temp};${crit_temp};0; "
            [[ -z "${no_perfdata}" ]] && _hw_perf+="psu_fan_${_pn//[^a-zA-Z0-9_]/_}_rpm=${_pfs//[^0-9]/};;;0; "
            _p_detail="PSU ${_pn}: status=${_pst} temp=${_pt:-N/A}°C fan=${_pfs}rpm fanstat=${_pfst}"
            if [[ "${_p_sev}" == "crit" ]]; then
                _hw_sev="crit"
                _hw_crit_lines+=("\\_ ${_p_st} ${_p_detail}\n")
            elif [[ "${_p_sev}" == "warn" ]]; then
                [[ "${_hw_sev}" != "crit" ]] && _hw_sev="warn"
                _hw_warn_lines+=("\\_ ${_p_st} ${_p_detail}\n")
            else
                _hw_ok_lines+=("\\_ ${_p_st} ${_p_detail}\n")
            fi
        done
        unset _psu_name _psu_temp _psu_fanspd _psu_fanstat _psu_status

        # Device temperatures
        declare -A _dtemp_name _dtemp_val
        while IFS=$'\x01' read -r _col _idx _val; do
            case "${_col}" in
                2) _dtemp_name["${_idx}"]="${_val}" ;;
                3) _dtemp_val["${_idx}"]="${_val}" ;;
            esac
        done < <(_snmp_walk "${_OID_DEV_TEMP_TABLE}" | _parse_snmp_table)

        for _idx in $(echo "${!_dtemp_name[@]}" | tr ' ' '\n' | sort -n); do
            _dtn="${_dtemp_name[${_idx}]}"
            _dtv="${_dtemp_val[${_idx}]//[^0-9]/}"
            [[ -z "${_dtv}" ]] && continue
            [[ -z "${no_perfdata}" ]] && _hw_perf+="dev_temp_${_dtn//[^a-zA-Z0-9_]/_}=${_dtv};${warn_temp};${crit_temp};0; "
            _dt_sev=$(_cmp_pct "${_dtv}" "${warn_temp}" "${crit_temp}")
            _dt_st=$(_sev_to_status "${_dt_sev}")
            if [[ "${_dt_sev}" == "crit" ]]; then
                _hw_sev="crit"
                _hw_crit_lines+=("\\_ ${_dt_st} Temp ${_dtn}: ${_dtv}°C (warn=${warn_temp} crit=${crit_temp})\n")
            elif [[ "${_dt_sev}" == "warn" ]]; then
                [[ "${_hw_sev}" != "crit" ]] && _hw_sev="warn"
                _hw_warn_lines+=("\\_ ${_dt_st} Temp ${_dtn}: ${_dtv}°C (warn=${warn_temp} crit=${crit_temp})\n")
            else
                _hw_ok_lines+=("\\_ ${_dt_st} Temp ${_dtn}: ${_dtv}°C\n")
            fi
        done
        unset _dtemp_name _dtemp_val

        # Device fans
        declare -A _fan_name _fan_spd _fan_stat
        while IFS=$'\x01' read -r _col _idx _val; do
            case "${_col}" in
                2) _fan_name["${_idx}"]="${_val}" ;;
                3) _fan_spd["${_idx}"]="${_val}" ;;
                4) _fan_stat["${_idx}"]="${_val}" ;;
            esac
        done < <(_snmp_walk "${_OID_DEV_FAN_TABLE}" | _parse_snmp_table)

        for _idx in $(echo "${!_fan_name[@]}" | tr ' ' '\n' | sort -n); do
            _fn="${_fan_name[${_idx}]}"
            _fs="${_fan_spd[${_idx}]:-0}"
            _fst="${_fan_stat[${_idx}]//[^0-9]/}"
            [[ -z "${no_perfdata}" ]] && _hw_perf+="fan_${_fn//[^a-zA-Z0-9_]/_}_rpm=${_fs//[^0-9]/};;;0; "
            if [[ "${_fst}" != "0" && -n "${_fst}" ]]; then
                _hw_sev="crit"
                _hw_crit_lines+=("\\_ ${status_crit} Fan ${_fn}: ${_fs}rpm (bad/removed)\n")
            else
                _hw_ok_lines+=("\\_ ${status_ok} Fan ${_fn}: ${_fs}rpm\n")
            fi
        done
        unset _fan_name _fan_spd _fan_stat

        # Voltage (informational)
        _hw_volt=$(_snmp_get "${_OID_HW_VOLTAGE}")
        _hw_psu_volt=$(_snmp_get "${_OID_HW_PSU_VOLTAGE}")
        if [[ "${_hw_volt}" != SNMP_* ]]; then
            _vv="${_hw_volt//[^0-9]/}"
            if [[ -n "${_vv}" && "${_vv}" -gt 0 ]]; then
                _hw_ok_lines+=("\\_ ${status_ok} Voltage: ${_vv}mV\n")
                [[ -z "${no_perfdata}" ]] && _hw_perf+="voltage_mv=${_vv};;;; "
            fi
        fi
        if [[ "${_hw_psu_volt}" != SNMP_* ]]; then
            _pvv="${_hw_psu_volt//[^0-9]/}"
            if [[ -n "${_pvv}" && "${_pvv}" -gt 0 ]]; then
                _hw_ok_lines+=("\\_ ${status_ok} PSU Voltage: ${_pvv}mV\n")
                [[ -z "${no_perfdata}" ]] && _hw_perf+="psu_voltage_mv=${_pvv};;;; "
            fi
        fi

        # Disk state
        _hw_disk_state=$(_snmp_get "${_OID_HW_DISK_STATUS}")
        if [[ "${_hw_disk_state}" != SNMP_* ]]; then
            _hw_disk_n="${_hw_disk_state//[^0-9-]/}"
            case "${_hw_disk_n}" in
                0)   _hw_ok_lines+=("\\_ ${status_ok}   Disk: Healthy\n") ;;
                1)   _hw_sev="crit"; _hw_crit_lines+=("\\_ ${status_crit} Disk: Not healthy\n") ;;
                -1)  _hw_ok_lines+=("\\_ ${status_unkn} Disk: Status unavailable\n") ;;
                *)   _hw_ok_lines+=("\\_ ${status_unkn} Disk: State ${_hw_disk_state}\n") ;;
            esac
        fi

        _hw_total=$(( ${#_hw_crit_lines[@]} + ${#_hw_warn_lines[@]} + ${#_hw_ok_lines[@]} ))
        if [[ "${_hw_total}" -eq 0 ]]; then
            fadc_output+="${status_unkn} - Hardware: No sensor data returned via SNMP\n"
            _update_exit 3
        else
            _hw_st=$(_sev_to_status "${_hw_sev}")
            [[ "${_hw_sev}" == "crit" ]] && _update_exit 2
            [[ "${_hw_sev}" == "warn" ]] && _update_exit 1

            if [[ "${_hw_sev}" == "ok" ]]; then
                fadc_output+="${_hw_st} - Hardware:${_vfws}All sensors OK\n"
            else
                fadc_output+="${_hw_st} - Hardware:${_vfws}Sensor alert\n"
            fi
            for _hl in "${_hw_crit_lines[@]}"; do fadc_output+="${_hl}"; done
            for _hl in "${_hw_warn_lines[@]}"; do fadc_output+="${_hl}"; done
            if [[ -n "${verbose}" ]]; then
                for _hl in "${_hw_ok_lines[@]}"; do fadc_output+="${_hl}"; done
            fi
            [[ -z "${no_perfdata}" && -n "${_hw_perf}" ]] && fadc_perf+="${_hw_perf}"
        fi
        unset _hw_crit_lines _hw_warn_lines _hw_ok_lines

        [[ -n "${verbose}" ]] && fadc_output+="---------------------------------------\n\n"
    elif [[ -n "${enable_hw}" ]]; then
        [[ -n "${verbose}" ]] && fadc_output+="Hardware Health:\n---------------------------------------\n"
        fadc_output+="${status_unkn} - Hardware: ${_snmp_unavail_msg:-SNMP credentials required (-SC or -u)}\n"
        [[ -n "${verbose}" ]] && fadc_output+="---------------------------------------\n\n"
        _update_exit 3
    else
        if [[ -n "${verbose}" && -n "${_snmp_unavail_msg}" ]]; then
            fadc_output+="Hardware Health:\n---------------------------------------\n"
            fadc_output+="${status_unkn} - Hardware: ${_snmp_unavail_msg}\n"
            fadc_output+="---------------------------------------\n\n"
            _update_exit 3
        else
            (( _snmp_skipped++ ))
        fi
    fi
fi

# ---------------------------------------------------------------------------
# -eIntf: Interface Status (API primary, SNMP fallback)
# ---------------------------------------------------------------------------
if [[ ( -n "${enable_intf}" || -n "${enable_all}" ) && -z "${disable_intf}" ]]; then
    _intf_done=""

    if [[ -n "${_api_avail}" ]]; then
        _intf_resp=$(_fadc_api_get "system_interface" "vdom=${fadc_vdom}")
        if _api_ok "${_intf_resp}"; then
            _intf_done=1
            [[ -n "${verbose}" ]] && fadc_output+="Interfaces:\n---------------------------------------\n"
            _intf_total=0; _intf_down=0
            declare -a _intf_lines

            while IFS=$'\x01' read -r _iname _iavail _iip; do
                (( _intf_total++ ))
                _iavail_lc="${_iavail,,}"
                if [[ "${_iavail_lc}" == "up" || "${_iavail_lc}" == "1" || "${_iavail_lc}" == "enable" ]]; then
                    _il_sev="${status_ok}"
                else
                    (( _intf_down++ ))
                    _il_sev="${status_crit}"
                fi
                _intf_lines+=("\\_ ${_il_sev} ${_iname}: ${_iip} (${_iavail})\n")
            done < <(echo "${_intf_resp}" | ${JQ} -r '
                (.payload // .results // [])[] |
                [
                    (.mkey // .name // "?"),
                    (.availability // .link_status // .status // "unknown"),
                    (.ip // "-")
                ] | join("")
            ' 2>/dev/null)

            _intf_up=$(( _intf_total - _intf_down ))
            if (( crit_intf_down > 0 && _intf_down >= crit_intf_down )); then
                _intf_sev="${status_crit}"; _update_exit 2
            elif (( warn_intf_down > 0 && _intf_down >= warn_intf_down )); then
                _intf_sev="${status_warn}"; _update_exit 1
            else
                _intf_sev="${status_ok}"
            fi

            fadc_output+="${_intf_sev} - Interfaces:${_vfws}${_intf_up}/${_intf_total} up\n"
            [[ -n "${verbose}" ]] && for _l in "${_intf_lines[@]}"; do fadc_output+="${_l}"; done
            [[ -z "${no_perfdata}" ]] && fadc_perf+="intf_up=${_intf_up} intf_down=${_intf_down} "
            unset _intf_lines
        fi
    fi

    if [[ -z "${_intf_done}" && -n "${_snmp_avail}" ]]; then
        _intf_done=1
        [[ -n "${verbose}" ]] && fadc_output+="Interfaces:\n---------------------------------------\n"
        _intf_total=0; _intf_down=0
        declare -A _net_name _net_status
        while IFS=$'\x01' read -r _col _idx _val; do
            case "${_col}" in
                2) _net_name["${_idx}"]="${_val}" ;;
                3) _net_status["${_idx}"]="${_val}" ;;
            esac
        done < <(_snmp_walk "${_OID_NET_TABLE}" | _parse_snmp_table)

        declare -a _intf_lines
        for _idx in $(echo "${!_net_name[@]}" | tr ' ' '\n' | sort -n); do
            _iname="${_net_name[${_idx}]}"
            _istat="${_net_status[${_idx}]}"
            (( _intf_total++ ))
            if [[ "${_istat,,}" == *"down"* || "${_istat}" == "2" ]]; then
                (( _intf_down++ ))
                _il_sev="${status_crit}"
            else
                _il_sev="${status_ok}"
            fi
            _intf_lines+=("\\_ ${_il_sev} ${_iname}: ${_istat}\n")
        done
        unset _net_name _net_status

        if [[ "${_intf_total}" -gt 0 ]]; then
            _intf_up=$(( _intf_total - _intf_down ))
            if (( crit_intf_down > 0 && _intf_down >= crit_intf_down )); then
                _intf_sev="${status_crit}"; _update_exit 2
            elif (( warn_intf_down > 0 && _intf_down >= warn_intf_down )); then
                _intf_sev="${status_warn}"; _update_exit 1
            else
                _intf_sev="${status_ok}"
            fi
            fadc_output+="${_intf_sev} - Interfaces:${_vfws}${_intf_up}/${_intf_total} up (via SNMP)\n"
            [[ -n "${verbose}" ]] && for _l in "${_intf_lines[@]}"; do fadc_output+="${_l}"; done
            [[ -z "${no_perfdata}" ]] && fadc_perf+="intf_up=${_intf_up} intf_down=${_intf_down} "
        else
            fadc_output+="${status_ok} - Interfaces: No interfaces found via SNMP\n"
        fi
        unset _intf_lines
    fi

    if [[ -z "${_intf_done}" ]]; then
        if [[ -n "${enable_intf}" ]]; then
            fadc_output+="${status_unkn} - Interfaces: API or SNMP credentials required\n"
            _update_exit 3
        else
            (( _snmp_skipped++ ))
        fi
    else
        [[ -n "${verbose}" ]] && fadc_output+="---------------------------------------\n\n"
    fi
fi

# ---------------------------------------------------------------------------
# -eCert: Local Certificate Expiry (API primary, SNMP fallback)
# ---------------------------------------------------------------------------
_cert_check_expiry() {
    local _cname="${1}" _cto="${2}"
    [[ -n "${_cert_bl["${_cname}"]}" ]] && return
    local _cto_norm="${_cto//\//-}"
    local _cto_ts; _cto_ts=$(date -d "${_cto_norm}" +%s 2>/dev/null)
    if [[ -z "${_cto_ts}" ]]; then
        _cert_ok_lines+=("\\_ ${status_unkn} ${_cname}: cannot parse expiry date (${_cto})\n"); return
    fi
    local _cert_days=$(( (_cto_ts - _today_ts) / 86400 ))
    if [[ "${_cert_days}" -lt 0 ]]; then
        (( _cert_crit++ ))
        _cert_crit_lines+=("\\_ ${status_crit} ${_cname}: EXPIRED $(( -_cert_days )) days ago (${_cto})\n")
    elif (( _cert_days <= crit_cert )); then
        (( _cert_crit++ ))
        _cert_crit_lines+=("\\_ ${status_crit} ${_cname}: expires in ${_cert_days} days (${_cto})\n")
    elif (( _cert_days <= warn_cert )); then
        (( _cert_warn++ ))
        _cert_warn_lines+=("\\_ ${status_warn} ${_cname}: expires in ${_cert_days} days (${_cto})\n")
    else
        (( _cert_ok++ ))
        _cert_ok_lines+=("\\_ ${status_ok} ${_cname}: expires in ${_cert_days} days (${_cto})\n")
    fi
}

if [[ ( -n "${enable_cert}" || -n "${enable_all}" ) && -z "${disable_cert}" ]]; then
    _cert_done=""

    declare -A _cert_bl
    if [[ -n "${cert_blacklist}" ]]; then
        IFS=',' read -ra _bl_arr <<< "${cert_blacklist}"
        for _bl in "${_bl_arr[@]}"; do _cert_bl["${_bl// /}"]=1; done
    fi
    declare -a _cert_crit_lines _cert_warn_lines _cert_ok_lines
    _cert_ok=0; _cert_warn=0; _cert_crit=0

    # API path
    if [[ -n "${_api_ext_avail}" ]]; then
        _cr=$(_fadc_api_get "certificate_local" "vdom=${fadc_vdom}")
        if _api_ok "${_cr}"; then
            _cert_done=1
            [[ -n "${verbose}" ]] && fadc_output+="Certificates:\n---------------------------------------\n"
            while IFS=$'\x01' read -r _cname _cto; do
                [[ -z "${_cname}" ]] && continue
                _cert_check_expiry "${_cname}" "${_cto}"
            done < <(echo "${_cr}" | ${JQ} -r '
                (try (.payload // []))[] |
                [(.mkey // .name // "?"), (.validto // ."valid-to" // .expiry // "")]
                | join("\u0001")
            ' 2>/dev/null)
        fi
    fi

    # SNMP path (fallback)
    if [[ -z "${_cert_done}" && -n "${_snmp_avail}" ]]; then
        _cert_done=1
        [[ -n "${verbose}" ]] && fadc_output+="Certificates:\n---------------------------------------\n"

        declare -A _cert_name _cert_validto
        while IFS=$'\x01' read -r _col _idx _val; do
            case "${_col}" in
                2) _cert_name["${_idx}"]="${_val}" ;;
                4) _cert_validto["${_idx}"]="${_val}" ;;
            esac
        done < <(_snmp_walk "${_OID_CERT_TABLE}" | _parse_snmp_table)

        _cert_total=${#_cert_name[@]}

        if [[ "${_cert_total}" -eq 0 ]]; then
            _snmp_probe=$(_snmp_get "${_OID_SYSUPTIME}")
            if [[ "${_snmp_probe}" == SNMP_* ]]; then
                [[ -n "${enable_cert}" ]] && { fadc_output+="${status_unkn} - Certificates: SNMP ${_snmp_probe}\n"; _update_exit 3; }
                _cert_done=""
            else
                fadc_output+="${status_ok} - Certificates: No local certificates found\n"
            fi
        else
            for _idx in $(echo "${!_cert_name[@]}" | tr ' ' '\n' | sort -n); do
                _cert_check_expiry "${_cert_name[${_idx}]}" "${_cert_validto[${_idx}]}"
            done
        fi
        unset _cert_name _cert_validto
    fi

    if [[ -n "${_cert_done}" && "${_cert_ok}" -eq 0 && "${_cert_warn}" -eq 0 && "${_cert_crit}" -eq 0 ]]; then
        fadc_output+="${status_ok} - Certificates: No local certificates found\n"
        [[ -n "${verbose}" ]] && fadc_output+="---------------------------------------\n\n"
    elif [[ -n "${_cert_done}" && ( "${_cert_ok}" -gt 0 || "${_cert_warn}" -gt 0 || "${_cert_crit}" -gt 0 ) ]]; then
        if [[ "${_cert_crit}" -gt 0 ]]; then
            _csev="${status_crit}"; _update_exit 2
        elif [[ "${_cert_warn}" -gt 0 ]]; then
            _csev="${status_warn}"; _update_exit 1
        else
            _csev="${status_ok}"
        fi
        _cert_summary="${_csev} - Certificates:${_vfws}${_cert_ok} ok"
        [[ "${_cert_warn}" -gt 0 ]] && _cert_summary+=", ${_cert_warn} expiring soon"
        [[ "${_cert_crit}" -gt 0 ]] && _cert_summary+=", ${_cert_crit} critical/expired"
        fadc_output+="${_cert_summary}\n"
        for _cl in "${_cert_crit_lines[@]}"; do fadc_output+="${_cl}"; done
        for _cl in "${_cert_warn_lines[@]}"; do fadc_output+="${_cl}"; done
        [[ -n "${verbose}" ]] && for _cl in "${_cert_ok_lines[@]}"; do fadc_output+="${_cl}"; done
        [[ -n "${verbose}" ]] && fadc_output+="---------------------------------------\n\n"
    fi
    [[ -z "${no_perfdata}" && -n "${_cert_done}" ]] && fadc_perf+="cert_ok=${_cert_ok} cert_warn=${_cert_warn} cert_crit=${_cert_crit} "
    unset _cert_bl _cert_crit_lines _cert_warn_lines _cert_ok_lines

    if [[ -z "${_cert_done}" ]]; then
        if [[ -n "${enable_cert}" ]]; then
            [[ -n "${verbose}" ]] && fadc_output+="Certificates:\n---------------------------------------\n"
            if [[ -n "${_snmp_unavail_msg}" ]]; then
                fadc_output+="${status_unkn} - Certificates: ${_snmp_unavail_msg}\n"
            elif [[ -n "${_api_ext_avail}" ]]; then
                fadc_output+="${status_unkn} - Certificates: endpoint not available on this firmware; SNMP credentials required\n"
            else
                fadc_output+="${status_unkn} - Certificates: API or SNMP credentials required\n"
            fi
            [[ -n "${verbose}" ]] && fadc_output+="---------------------------------------\n\n"
            _update_exit 3
        elif [[ -n "${verbose}" && -n "${_snmp_unavail_msg}" ]]; then
            fadc_output+="Certificates:\n---------------------------------------\n"
            fadc_output+="${status_unkn} - Certificates: ${_snmp_unavail_msg}\n"
            fadc_output+="---------------------------------------\n\n"
            _update_exit 3
        else
            (( _snmp_skipped++ ))
        fi
    fi
fi

# ---------------------------------------------------------------------------
# -eLic: License Status (API)
# ---------------------------------------------------------------------------
if [[ ( -n "${enable_lic}" || -n "${enable_all}" ) && -z "${disable_lic}" ]]; then
    _lic_done=""

    if [[ -n "${_api_ext_avail}" ]]; then
        _lic_resp=$(_fadc_api_get "system_license")
        if _api_ok "${_lic_resp}"; then
            _lic_done=1
            _lic_now=$(date +%s)
            _lic_warn_sec=$(( warn_lic * 86400 ))
            _lic_crit_sec=$(( crit_lic * 86400 ))
            _lic_ok=0; _lic_warn=0; _lic_crit=0
            declare -a _lic_crit_lines _lic_warn_lines _lic_ok_lines

            while IFS=$'\x01' read -r _lname _lstatus _lexpiry; do
                [[ -z "${_lname}" || "${_lname}" == "?" ]] && continue
                _lexp_epoch=0
                [[ -n "${_lexpiry}" && "${_lexpiry}" != "null" ]] && \
                    _lexp_epoch=$(date -d "${_lexpiry}" +%s 2>/dev/null || echo 0)
                _ldiff=$(( _lexp_epoch > 0 ? _lexp_epoch - _lic_now : 0 ))
                _ldays=$(( _ldiff / 86400 ))
                if [[ "${_lstatus,,}" == "expired" || ( "${_lexp_epoch}" -gt 0 && "${_ldiff}" -lt 0 ) ]]; then
                    (( _lic_crit++ ))
                    _lic_crit_lines+=("\\_ ${status_crit} ${_lname}: EXPIRED (${_lexpiry:-unknown})\n")
                elif [[ "${_lexp_epoch}" -gt 0 && "${_ldiff}" -lt "${_lic_crit_sec}" ]]; then
                    (( _lic_crit++ ))
                    _lic_crit_lines+=("\\_ ${status_crit} ${_lname}: expires in ${_ldays}d (${_lexpiry})\n")
                elif [[ "${_lexp_epoch}" -gt 0 && "${_ldiff}" -lt "${_lic_warn_sec}" ]]; then
                    (( _lic_warn++ ))
                    _lic_warn_lines+=("\\_ ${status_warn} ${_lname}: expires in ${_ldays}d (${_lexpiry})\n")
                elif [[ "${_lexp_epoch}" -gt 0 ]]; then
                    (( _lic_ok++ ))
                    _lic_ok_lines+=("\\_ ${status_ok} ${_lname}: valid (${_ldays}d left)\n")
                else
                    (( _lic_ok++ ))
                    _lic_ok_lines+=("\\_ ${status_ok} ${_lname}: ${_lstatus}\n")
                fi
            done < <(echo "${_lic_resp}" | ${JQ} -r '
                (try (.payload // []))[] |
                [(.mkey // .name // "?"), (.status // "unknown"), (.expiry_date // .expires // "")]
                | join("")
            ' 2>/dev/null)

            [[ -n "${verbose}" ]] && fadc_output+="Licenses:\n---------------------------------------\n"
            _lic_total=$(( _lic_ok + _lic_warn + _lic_crit ))
            if [[ "${_lic_total}" -eq 0 ]]; then
                fadc_output+="${status_ok} - Licenses: none found\n"
            elif [[ "${_lic_crit}" -gt 0 ]]; then
                fadc_output+="${status_crit} - Licenses:${_vfws}${_lic_crit} critical/expired, ${_lic_warn} warning, ${_lic_ok} ok\n"
                _update_exit 2
                for _ll in "${_lic_crit_lines[@]}"; do fadc_output+="${_ll}"; done
                for _ll in "${_lic_warn_lines[@]}"; do fadc_output+="${_ll}"; done
                [[ -n "${verbose}" ]] && for _ll in "${_lic_ok_lines[@]}"; do fadc_output+="${_ll}"; done
            elif [[ "${_lic_warn}" -gt 0 ]]; then
                fadc_output+="${status_warn} - Licenses:${_vfws}${_lic_warn} expiring soon, ${_lic_ok} ok\n"
                _update_exit 1
                for _ll in "${_lic_warn_lines[@]}"; do fadc_output+="${_ll}"; done
                [[ -n "${verbose}" ]] && for _ll in "${_lic_ok_lines[@]}"; do fadc_output+="${_ll}"; done
            else
                fadc_output+="${status_ok} - Licenses:${_vfws}${_lic_ok} ok\n"
                [[ -n "${verbose}" ]] && for _ll in "${_lic_ok_lines[@]}"; do fadc_output+="${_ll}"; done
            fi
            [[ -z "${no_perfdata}" ]] && fadc_perf+="lic_ok=${_lic_ok} lic_warn=${_lic_warn} lic_crit=${_lic_crit} "
            [[ -n "${verbose}" ]] && fadc_output+="---------------------------------------\n\n"
            unset _lic_crit_lines _lic_warn_lines _lic_ok_lines
        fi
    fi

    if [[ -z "${_lic_done}" ]]; then
        if [[ -n "${enable_lic}" ]]; then
            if [[ -n "${_api_ext_avail}" ]]; then
                fadc_output+="${status_unkn} - Licenses: endpoint not available on this firmware\n"
            else
                fadc_output+="${status_unkn} - Licenses: API credentials required\n"
            fi
            _update_exit 3
        else
            (( _snmp_skipped++ ))
        fi
    fi
fi

# ---------------------------------------------------------------------------
# -eNTP: NTP Configuration (API via system_time_ntp)
# ---------------------------------------------------------------------------
if [[ ( -n "${enable_ntp}" || -n "${enable_all}" ) && -z "${disable_ntp}" ]]; then
    _ntp_done=""

    if [[ -n "${_api_ext_avail}" ]]; then
        _ntp_resp=$(_fadc_api_get "system_time_ntp")
        if _api_ok "${_ntp_resp}"; then
            _ntp_done=1
            _ntp_sync=$(echo "${_ntp_resp}" | ${JQ} -r '.payload.ntpsync // ""' 2>/dev/null)
            _ntp_server=$(echo "${_ntp_resp}" | ${JQ} -r '
                (try (.payload.ntp_server // []))[0] // ""
            ' 2>/dev/null)
            _ntp_interval=$(echo "${_ntp_resp}" | ${JQ} -r '.payload.syncinterval // ""' 2>/dev/null)
            _ntp_count=$(echo "${_ntp_resp}" | ${JQ} -r '.payload.ntp_server_count // 0' 2>/dev/null)
            [[ "${_ntp_server}" == "null" ]] && _ntp_server=""

            [[ -n "${verbose}" ]] && fadc_output+="NTP:\n---------------------------------------\n"
            if [[ "${_ntp_sync,,}" == "disable" ]]; then
                fadc_output+="${status_crit} - NTP:${_vfws}disabled\n"
                _update_exit 2
            elif [[ "${_ntp_count}" == "0" || -z "${_ntp_server}" ]]; then
                fadc_output+="${status_warn} - NTP:${_vfws}enabled but no NTP server configured\n"
                _update_exit 1
            else
                fadc_output+="${status_ok} - NTP:${_vfws}enabled, server: ${_ntp_server}${_ntp_count:+ (${_ntp_count} total)}\n"
            fi
            [[ -n "${verbose}" ]] && {
                _ntp_all=$(echo "${_ntp_resp}" | ${JQ} -r '(try (.payload.ntp_server // []))[] // empty' 2>/dev/null)
                while IFS= read -r _ns; do
                    [[ -n "${_ns}" ]] && fadc_output+="\\_ ${status_ok} Server:   ${_ns}\n"
                done <<< "${_ntp_all}"
                [[ -n "${_ntp_sync}"     ]] && fadc_output+="\\_ ${status_ok} Sync:     ${_ntp_sync}\n"
                [[ -n "${_ntp_interval}" ]] && fadc_output+="\\_ ${status_ok} Interval: ${_ntp_interval}s\n"
                fadc_output+="---------------------------------------\n\n"
            }
            [[ -z "${no_perfdata}" ]] && fadc_perf+="ntp_servers=${_ntp_count:-0} "
        fi
    fi

    if [[ -z "${_ntp_done}" ]]; then
        if [[ -n "${enable_ntp}" ]]; then
            fadc_output+="${status_unkn} - NTP: API credentials required\n"
            _update_exit 3
        else
            (( _snmp_skipped++ ))
        fi
    fi
fi

# ---------------------------------------------------------------------------
# -eDNS: DNS Server Configuration (API via system_dns)
# ---------------------------------------------------------------------------
if [[ ( -n "${enable_dns}" || -n "${enable_all}" ) && -z "${disable_dns}" ]]; then
    _dns_done=""

    if [[ -n "${_api_ext_avail}" ]]; then
        _dns_resp=$(_fadc_api_get "system_dns")
        if _api_ok "${_dns_resp}"; then
            _dns_done=1
            _dns_primary=$(echo "${_dns_resp}" | ${JQ} -r '.payload.ip_primary // null' 2>/dev/null)
            _dns_secondary=$(echo "${_dns_resp}" | ${JQ} -r '.payload.ip_second // null' 2>/dev/null)
            _dns_domain=$(echo "${_dns_resp}" | ${JQ} -r '
                .payload | (try (.domain // .search_domain // .domain_name // []) | if type == "array" then join(", ") else . end) // ""
            ' 2>/dev/null)
            [[ "${_dns_primary}"   == "null" ]] && _dns_primary=""
            [[ "${_dns_secondary}" == "null" ]] && _dns_secondary=""
            [[ "${_dns_domain}"    == "null" ]] && _dns_domain=""

            [[ -n "${verbose}" ]] && fadc_output+="DNS:\n---------------------------------------\n"
            if [[ -z "${_dns_primary}" ]]; then
                fadc_output+="${status_warn} - DNS:${_vfws}no DNS server configured\n"
                _update_exit 1
            else
                _dns_sum="${_dns_primary}"
                [[ -n "${_dns_secondary}" ]] && _dns_sum+=", ${_dns_secondary}"
                fadc_output+="${status_ok} - DNS:${_vfws}${_dns_sum}\n"
            fi
            [[ -n "${verbose}" ]] && {
                [[ -n "${_dns_primary}"   ]] && fadc_output+="\\_ ${status_ok} Primary:   ${_dns_primary}\n"
                [[ -n "${_dns_secondary}" ]] && fadc_output+="\\_ ${status_ok} Secondary: ${_dns_secondary}\n"
                [[ -n "${_dns_domain}"    ]] && fadc_output+="\\_ ${status_ok} Domain:    ${_dns_domain}\n"
                fadc_output+="---------------------------------------\n\n"
            }
        fi
    fi

    if [[ -z "${_dns_done}" ]]; then
        if [[ -n "${enable_dns}" ]]; then
            if [[ -n "${_api_ext_avail}" ]]; then
                fadc_output+="${status_unkn} - DNS: endpoint not available on this firmware\n"
            else
                fadc_output+="${status_unkn} - DNS: API credentials required\n"
            fi
            _update_exit 3
        else
            (( _snmp_skipped++ ))
        fi
    fi
fi

# ---------------------------------------------------------------------------
# -eSyslog: Syslog Server Configuration
# Tries log_setting_remote (v5.x+ array of remote destinations) first,
# then log_syslogd_setting (older FW single-object syslogd config).
# ---------------------------------------------------------------------------
if [[ ( -n "${enable_syslog}" || -n "${enable_all}" ) && -z "${disable_syslog}" ]]; then
    _syslog_done=""

    if [[ -n "${_api_ext_avail}" ]]; then
        # Try newer array endpoint first, then classic single-object syslogd
        _sl_resp=$(_fadc_api_get "log_setting_remote")
        _sl_endpoint="log_setting_remote"
        if ! _api_ok "${_sl_resp}"; then
            _sl_resp=$(_fadc_api_get "log_syslogd_setting")
            _sl_endpoint="log_syslogd_setting"
        fi

        if _api_ok "${_sl_resp}"; then
            _syslog_done=1
            _sl_payload_type=$(echo "${_sl_resp}" | ${JQ} -r '.payload | type' 2>/dev/null)

            if [[ "${_sl_payload_type}" == "array" ]]; then
                _sl_count=$(echo "${_sl_resp}" | ${JQ} -r '.payload | length' 2>/dev/null)
            else
                # Single syslogd object: count as 1 if status=enable, 0 otherwise
                _sl_en=$(echo "${_sl_resp}" | ${JQ} -r '.payload.status // .payload.enable // "disable"' 2>/dev/null)
                [[ "${_sl_en}" == "enable" ]] && _sl_count=1 || _sl_count=0
            fi
            _sl_count="${_sl_count:-0}"

            if [[ "${_sl_count}" == "0" ]]; then
                if [[ -n "${enable_syslog}" ]]; then
                    [[ -n "${verbose}" ]] && fadc_output+="Syslog:\n---------------------------------------\n"
                    fadc_output+="${status_warn} - Syslog:${_vfws}no syslog destinations configured\n"
                    _update_exit 1
                fi
            else
                [[ -n "${verbose}" ]] && fadc_output+="Syslog:\n---------------------------------------\n"
                fadc_output+="${status_ok} - Syslog:${_vfws}${_sl_count} destination(s) configured\n"
            fi

            if [[ -n "${verbose}" && "${_sl_count}" != "0" ]]; then
                while IFS=$'\x01' read -r _sl_srv _sl_port _sl_proto _sl_st; do
                    [[ -z "${_sl_srv}" ]] && continue
                    fadc_output+="  \\_ ${status_ok} ${_sl_srv}:${_sl_port}${_sl_proto:+ (${_sl_proto})}${_sl_st:+ [${_sl_st}]}\n"
                done < <(echo "${_sl_resp}" | ${JQ} -r '
                    (if (.payload | type) == "array" then .payload[] else .payload end) |
                    [(.server // .ip // .address // .mkey // "?"),
                     (.port // 514 | tostring),
                     (.proto // .protocol // "udp"),
                     (.status // .enable // "")]
                    | join("")
                ' 2>/dev/null)
                fadc_output+="---------------------------------------\n\n"
            fi
            [[ -z "${no_perfdata}" ]] && fadc_perf+="syslog_destinations=${_sl_count} "
        fi
    fi

    if [[ -z "${_syslog_done}" ]]; then
        if [[ -n "${enable_syslog}" ]]; then
            if [[ -n "${_api_ext_avail}" ]]; then
                fadc_output+="${status_unkn} - Syslog: endpoint not available on this firmware (tried log_setting_remote, log_syslogd_setting)\n"
            else
                fadc_output+="${status_unkn} - Syslog: API credentials required\n"
            fi
            _update_exit 3
        else
            (( _snmp_skipped++ ))
        fi
    fi
fi
# ---------------------------------------------------------------------------
# -ePool: Load Balance Pool Health (API via load_balance_pool)
# ---------------------------------------------------------------------------
if [[ ( -n "${enable_pool}" || -n "${enable_all}" ) && -z "${disable_pool}" ]]; then
    _pool_done=""

    if [[ -n "${_api_ext_avail}" ]]; then
        _pool_resp=$(_fadc_api_get "load_balance_pool")
        if _api_ok "${_pool_resp}"; then
            _pool_total=0; _pool_healthy=0; _pool_partial=0; _pool_down=0
            declare -a _pool_crit_lines _pool_warn_lines _pool_ok_lines

            while IFS=$'\x01' read -r _pname _pavail _pmtotal _pmhealthy; do
                [[ -z "${_pname}" ]] && continue
                (( _pool_total++ ))
                _pavail_up="${_pavail^^}"
                if [[ "${_pavail_up}" == "HEALTHY" ]]; then
                    (( _pool_healthy++ ))
                    _pool_ok_lines+=("\\_ ${status_ok} ${_pname}: ${_pavail} (${_pmhealthy}/${_pmtotal} members up)\n")
                elif [[ "${_pavail_up}" == "PARTIAL" ]]; then
                    (( _pool_partial++ ))
                    _pool_warn_lines+=("\\_ ${status_warn} ${_pname}: ${_pavail} (${_pmhealthy}/${_pmtotal} members up)\n")
                else
                    (( _pool_down++ ))
                    _pool_crit_lines+=("\\_ ${status_crit} ${_pname}: ${_pavail:-DOWN} (${_pmhealthy}/${_pmtotal} members up)\n")
                fi
            done < <(echo "${_pool_resp}" | ${JQ} -r '
                (try (.payload // []))[] |
                [(.mkey // "?"),
                 (.availability // "UNKNOWN"),
                 (.pool_member_count // 0 | tostring),
                 ([try (.pool_member[] | select(.hc_status == "1"))] | length | tostring)]
                | join("")
            ' 2>/dev/null)

            _pool_done=1
            if [[ "${_pool_down}" -ge "${crit_pool_down}" && "${crit_pool_down}" -gt 0 ]]; then
                _pool_st="${status_crit}"; _update_exit 2
            elif [[ "${_pool_partial}" -ge "${warn_pool_down}" && "${warn_pool_down}" -gt 0 ]] || \
                 [[ "${_pool_down}" -gt 0 ]]; then
                _pool_st="${status_warn}"; _update_exit 1
            else
                _pool_st="${status_ok}"
            fi

            [[ -n "${verbose}" ]] && fadc_output+="Load Balance Pools:\n---------------------------------------\n"
            fadc_output+="${_pool_st} - Pools:${_vfws}${_pool_total} total, ${_pool_healthy} healthy${_pool_partial:+, ${_pool_partial} partial}${_pool_down:+, ${_pool_down} down}\n"
            if [[ -n "${verbose}" ]]; then
                for _l in "${_pool_crit_lines[@]}"; do fadc_output+="${_l}"; done
                for _l in "${_pool_warn_lines[@]}"; do fadc_output+="${_l}"; done
                for _l in "${_pool_ok_lines[@]}"; do fadc_output+="${_l}"; done
                fadc_output+="---------------------------------------\n\n"
            else
                for _l in "${_pool_crit_lines[@]}"; do fadc_output+="${_l}"; done
                for _l in "${_pool_warn_lines[@]}"; do fadc_output+="${_l}"; done
            fi
            [[ -z "${no_perfdata}" ]] && fadc_perf+="pools_total=${_pool_total} pools_healthy=${_pool_healthy} pools_partial=${_pool_partial} pools_down=${_pool_down} "
            unset _pool_crit_lines _pool_warn_lines _pool_ok_lines
        fi
    fi

    if [[ -z "${_pool_done}" ]]; then
        if [[ -n "${enable_pool}" ]]; then
            fadc_output+="${status_unkn} - Pools: API credentials required\n"
            _update_exit 3
        else
            (( _snmp_skipped++ ))
        fi
    fi
fi

# ---------------------------------------------------------------------------
# -eAdmin: Admin Account Security Audit (API via system_admin)
# ---------------------------------------------------------------------------
if [[ ( -n "${enable_admin}" || -n "${enable_all}" ) && -z "${disable_admin}" ]]; then
    _admin_done=""

    if [[ -n "${_api_ext_avail}" ]]; then
        _adm_resp=$(_fadc_api_get "system_admin")
        if _api_ok "${_adm_resp}"; then
            _admin_done=1
            _adm_total=0; _adm_insecure_host=0; _adm_no_tfa=0
            declare -a _adm_warn_lines _adm_ok_lines

            while IFS=$'\x01' read -r _aname _aprofile _atrusted _atfa; do
                [[ -z "${_aname}" ]] && continue
                (( _adm_total++ ))
                _adm_issues=""
                if [[ "${_atrusted}" =~ (^|[[:space:]])0\.0\.0\.0/0 ]]; then
                    (( _adm_insecure_host++ ))
                    _adm_issues+=" unrestricted-host"
                fi
                if [[ "${_atfa}" == "none" && -z "${no_admin_tfa_warn}" ]]; then
                    (( _adm_no_tfa++ ))
                    _adm_issues+=" no-2FA"
                fi
                if [[ -n "${_adm_issues}" ]]; then
                    _adm_warn_lines+=("\\_ ${status_warn} ${_aname} (${_aprofile}):${_adm_issues}\n")
                else
                    _adm_ok_lines+=("\\_ ${status_ok} ${_aname} (${_aprofile}) 2FA=${_atfa}\n")
                fi
            done < <(echo "${_adm_resp}" | ${JQ} -r '
                (try (.payload // []))[] |
                [(.mkey // "?"), (.profile // ""),
                 (.["trusted-host"] // "0.0.0.0/0"),
                 (.["tfa-type"] // "none")]
                | join("")
            ' 2>/dev/null)

            _adm_warn_total=$(( _adm_insecure_host + _adm_no_tfa ))
            if [[ "${_adm_warn_total}" -gt 0 ]]; then
                _adm_st="${status_warn}"; _update_exit 1
            else
                _adm_st="${status_ok}"
            fi

            [[ -n "${verbose}" ]] && fadc_output+="Admin Accounts:\n---------------------------------------\n"
            fadc_output+="${_adm_st} - Admins:${_vfws}${_adm_total} total${_adm_insecure_host:+, ${_adm_insecure_host} unrestricted host}${_adm_no_tfa:+, ${_adm_no_tfa} no 2FA}\n"
            if [[ -n "${verbose}" ]] || [[ "${_adm_warn_total}" -gt 0 ]]; then
                for _l in "${_adm_warn_lines[@]}"; do fadc_output+="${_l}"; done
                [[ -n "${verbose}" ]] && for _l in "${_adm_ok_lines[@]}"; do fadc_output+="${_l}"; done
            fi
            [[ -n "${verbose}" ]] && fadc_output+="---------------------------------------\n\n"
            [[ -z "${no_perfdata}" ]] && fadc_perf+="admins=${_adm_total} admins_insecure=${_adm_warn_total} "
            unset _adm_warn_lines _adm_ok_lines
        fi
    fi

    if [[ -z "${_admin_done}" ]]; then
        if [[ -n "${enable_admin}" ]]; then
            fadc_output+="${status_unkn} - Admins: API credentials required\n"
            _update_exit 3
        else
            (( _snmp_skipped++ ))
        fi
    fi
fi

# ---------------------------------------------------------------------------
# -eDDoS: DDoS Attack Status (SNMP)
# ---------------------------------------------------------------------------
if [[ ( -n "${enable_ddos}" || -n "${enable_all}" ) && -z "${disable_ddos}" ]]; then
    if [[ -n "${_snmp_avail}" ]]; then
        _ddos_raw=$(_snmp_get "${_OID_DDOS_STATUS}")
        [[ -n "${verbose}" ]] && fadc_output+="DDoS Protection:\n---------------------------------------\n"
        if [[ "${_ddos_raw}" == SNMP_* ]]; then
            [[ -n "${enable_ddos}" ]] && { fadc_output+="${status_unkn} - DDoS: SNMP ${_ddos_raw}\n"; _update_exit 3; }
        elif [[ "${_ddos_raw//[^0-9]/}" == "1" ]]; then
            fadc_output+="${status_crit} - DDoS:${_vfws}Attack in progress!\n"
            _update_exit 2
        else
            fadc_output+="${status_ok} - DDoS:${_vfws}No active attack\n"
        fi
        [[ -z "${no_perfdata}" ]] && fadc_perf+="ddos_active=${_ddos_raw//[^0-9]/} "
        [[ -n "${verbose}" ]] && fadc_output+="---------------------------------------\n\n"
    else
        if [[ -n "${enable_ddos}" ]]; then
            [[ -n "${verbose}" ]] && fadc_output+="DDoS Protection:\n---------------------------------------\n"
            fadc_output+="${status_unkn} - DDoS: ${_snmp_unavail_msg:-SNMP credentials (-SC or -u) required}\n"
            [[ -n "${verbose}" ]] && fadc_output+="---------------------------------------\n\n"
            _update_exit 3
        else
            (( _snmp_skipped++ ))
        fi
    fi
fi

# ---------------------------------------------------------------------------
# -eUp: System Uptime (API primary, SNMP fallback)
# ---------------------------------------------------------------------------
if [[ ( -n "${enable_up}" || -n "${enable_all}" ) && -z "${disable_up}" ]]; then
    _up_done=""

    # API path: platform/info returns systemUptime as "35d, 7h, 4m, 21s"
    if [[ -n "${_api_ext_avail}" ]]; then
        _up_api_str=$(echo "${_api_platform_data}" | ${JQ} -r '.payload.systemUptime // ""' 2>/dev/null)
        if [[ -n "${_up_api_str}" ]]; then
            _up_done=1
            _up_str="${_up_api_str}"
            _uptime_min=0; _uptime_sec=0
            [[ "${_up_api_str}" =~ ([0-9]+)d ]] && _uptime_min=$(( _uptime_min + BASH_REMATCH[1]*1440 )) && _uptime_sec=$(( _uptime_sec + BASH_REMATCH[1]*86400 ))
            [[ "${_up_api_str}" =~ ([0-9]+)h ]] && _uptime_min=$(( _uptime_min + BASH_REMATCH[1]*60 ))   && _uptime_sec=$(( _uptime_sec + BASH_REMATCH[1]*3600 ))
            [[ "${_up_api_str}" =~ ([0-9]+)m ]] && _uptime_min=$(( _uptime_min + BASH_REMATCH[1] ))      && _uptime_sec=$(( _uptime_sec + BASH_REMATCH[1]*60 ))
            [[ "${_up_api_str}" =~ ([0-9]+)s ]] && _uptime_sec=$(( _uptime_sec + BASH_REMATCH[1] ))
            _up_sev="${status_ok}"
            if (( warn_reboot_minutes > 0 && _uptime_min < warn_reboot_minutes )); then
                _up_sev="${status_warn}"; _update_exit 1
            fi
            fadc_output+="${_up_sev} - Uptime (API):${_vfws}${_up_str}\n"
            [[ -z "${no_perfdata}" ]] && fadc_perf+="uptime_min=${_uptime_min} uptime_seconds=${_uptime_sec} "
        fi
    fi

    # SNMP path (fallback)
    if [[ -z "${_up_done}" && -n "${_snmp_avail}" ]]; then
        _uptime_raw=$(_snmp_get "${_OID_SYSUPTIME}")

        if [[ "${_uptime_raw}" == SNMP_* ]]; then
            [[ -n "${enable_up}" ]] && { fadc_output+="${status_unkn} - Uptime: SNMP ${_uptime_raw}\n"; _update_exit 3; }
        else
            _up_done=1
            _uptime_min=0; _uptime_sec=0
            if [[ "${_uptime_raw}" =~ ^([0-9]+):([0-9]+):([0-9]+):([0-9]+) ]]; then
                _uptime_min=$(( BASH_REMATCH[1] * 1440 + BASH_REMATCH[2] * 60 + BASH_REMATCH[3] ))
                _uptime_sec=$(( BASH_REMATCH[1] * 86400 + BASH_REMATCH[2] * 3600 + BASH_REMATCH[3] * 60 + BASH_REMATCH[4] ))
                _up_str="${BASH_REMATCH[1]}d ${BASH_REMATCH[2]}h ${BASH_REMATCH[3]}m"
            elif [[ "${_uptime_raw}" =~ ^([0-9]+):([0-9]+):([0-9]+)$ ]]; then
                _uptime_min=$(( BASH_REMATCH[1] * 60 + BASH_REMATCH[2] ))
                _uptime_sec=$(( BASH_REMATCH[1] * 3600 + BASH_REMATCH[2] * 60 + BASH_REMATCH[3] ))
                _up_str="${BASH_REMATCH[1]}h ${BASH_REMATCH[2]}m"
            elif [[ "${_uptime_raw}" =~ ^[0-9]+$ ]]; then
                _uptime_min=$(( _uptime_raw / 6000 ))
                _uptime_sec=$(( _uptime_raw / 100 ))
                _up_str="${_uptime_min}m (${_uptime_raw} centiseconds)"
            else
                _up_str="${_uptime_raw}"
            fi

            _up_sev="${status_ok}"
            if (( warn_reboot_minutes > 0 && _uptime_min < warn_reboot_minutes )); then
                _up_sev="${status_warn}"; _update_exit 1
            fi

            fadc_output+="${_up_sev} - Uptime:${_vfws}${_up_str}\n"
            [[ -z "${no_perfdata}" ]] && fadc_perf+="uptime_min=${_uptime_min} uptime_seconds=${_uptime_sec} "
        fi
    fi

    if [[ -z "${_up_done}" ]]; then
        if [[ -n "${enable_up}" ]]; then
            fadc_output+="${status_unkn} - Uptime: ${_snmp_unavail_msg:-API (apiadmin) or SNMP credentials (-SC/-u) needed}\n"
            _update_exit 3
        elif [[ -n "${verbose}" && -n "${_snmp_unavail_msg}" ]]; then
            fadc_output+="${status_unkn} - Uptime: ${_snmp_unavail_msg}\n"
            _update_exit 3
        else
            (( _snmp_skipped++ ))
        fi
    fi
fi

# SNMP credentials were given but probe failed: report as UNKNOWN
if [[ "${_snmp_skipped}" -gt 0 && -n "${_snmp_unavail_msg}" ]]; then
    fadc_output+="${status_unkn} - SNMP checks (${_snmp_skipped} skipped): ${_snmp_unavail_msg}\n"
    _update_exit 3
fi
# When no SNMP creds given at all, checks silently skip — no noise in API-only mode

# ---------------------------------------------------------------------------
# -eLogwatch: Log entry monitoring (API; explicit only — not part of -A)
# ---------------------------------------------------------------------------
if [[ -n "${enable_logwatch}" && -z "${disable_logwatch}" ]]; then
    if [[ -n "${_api_ext_avail}" ]]; then
        [[ -n "${verbose}" ]] && fadc_output+="Logwatch:\n---------------------------------------\n"
        _lw_resp=$(_fadc_api_get "${logwatch_endpoint}" "rows=${logwatch_rows}")
        if _api_ok "${_lw_resp}"; then
            _lw_total=0; _lw_crit=0; _lw_warn=0; _lw_match=0
            declare -a _lw_lines

            while IFS=$'\x01' read -r _lw_level _lw_date _lw_msg; do
                (( _lw_total++ ))
                if [[ -n "${logwatch_filter}" ]]; then
                    [[ "${_lw_msg}" =~ ${logwatch_filter} ]] || continue
                fi
                (( _lw_match++ ))
                _lw_level_lc="${_lw_level,,}"
                if [[ -z "${logwatch_filter}" ]]; then
                    case "${_lw_level_lc}" in
                        emergency|alert|critical)
                            (( _lw_crit++ ))
                            _lw_lines+=("${status_crit} - [${_lw_level}] ${_lw_date}: ${_lw_msg}") ;;
                        error|warning|warn)
                            (( _lw_warn++ ))
                            _lw_lines+=("${status_warn} - [${_lw_level}] ${_lw_date}: ${_lw_msg}") ;;
                    esac
                else
                    _lw_lines+=("[${_lw_level}] ${_lw_date}: ${_lw_msg}")
                fi
            done < <(echo "${_lw_resp}" | ${JQ} -r '
                (try (.payload // []))[] |
                [(.level // .severity // "info"),
                 (.date // .time // .datetime // ""),
                 (.msg // .message // "")]
                | join("")
            ' 2>/dev/null)

            if [[ -n "${logwatch_filter}" ]]; then
                _lw_sev="${status_ok}"
                if (( crit_logwatch >= 0 && _lw_match >= crit_logwatch )) 2>/dev/null; then
                    _lw_sev="${status_crit}"; _update_exit 2
                elif (( _lw_match >= warn_logwatch )) 2>/dev/null; then
                    _lw_sev="${status_warn}"; _update_exit 1
                fi
                if [[ "${_lw_sev}" != "${status_ok}" ]]; then
                    for _lw_l in "${_lw_lines[@]}"; do fadc_output+="${status_crit} - Logwatch ${_lw_l}\n"; done
                elif [[ -n "${verbose}" ]]; then
                    for _lw_l in "${_lw_lines[@]}"; do fadc_output+="${status_ok} - Logwatch ${_lw_l}\n"; done
                fi
                fadc_output+="${_lw_sev} - Logwatch:${_vfws}${_lw_match} match(es) in last ${_lw_total} entries\n"
            else
                [[ -n "${verbose}" ]] && for _lw_l in "${_lw_lines[@]}"; do fadc_output+="${_lw_l}\n"; done
                if [[ "${_lw_crit}" -gt 0 || "${_lw_warn}" -gt 0 ]]; then
                    _lw_sev="${status_crit}"; [[ "${_lw_crit}" -eq 0 ]] && _lw_sev="${status_warn}"
                    [[ "${_lw_crit}" -gt 0 ]] && _update_exit 2 || _update_exit 1
                    fadc_output+="${_lw_sev} - Logwatch:${_vfws}${_lw_match} issue(s) in last ${_lw_total} entries (crit: ${_lw_crit}, warn: ${_lw_warn})\n"
                else
                    fadc_output+="${status_ok} - Logwatch:${_vfws}no critical/error entries in last ${_lw_total} entries\n"
                fi
            fi
            [[ -z "${no_perfdata}" ]] && fadc_perf+="logwatch_hits=${_lw_match} logwatch_crit=${_lw_crit} logwatch_warn=${_lw_warn} "
            unset _lw_lines
        else
            fadc_output+="${status_unkn} - Logwatch: endpoint '${logwatch_endpoint}' not available or empty\n"
            _update_exit 3
        fi
        [[ -n "${verbose}" ]] && fadc_output+="---------------------------------------\n\n"
    else
        fadc_output+="${status_unkn} - Logwatch: API credentials required\n"
        _update_exit 3
    fi
fi

# ---------------------------------------------------------------------------
# Output
# ---------------------------------------------------------------------------
if [[ -z "${fadc_output}" ]]; then
    echo "${status_unkn} - No checks performed (no applicable auth method available)"
    exit 3
fi

if [[ -n "${silent}" ]]; then
    _out=$(printf "%b" "${fadc_output}" | grep -E '^\[(WARNING|CRITICAL|UNKNOWN)\]')
    if [[ -z "${_out}" ]]; then
        echo "${status_ok} - All checks passed"
    else
        printf "%s\n" "${_out}"
    fi
else
    printf "%b" "${fadc_output}"
fi

if [[ -z "${no_perfdata}" && -n "${fadc_perf}" ]]; then
    printf "| %s\n" "${fadc_perf% }"
fi

exit "${_exit_code}"
