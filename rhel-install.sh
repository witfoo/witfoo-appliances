#!/bin/bash
#
# Install the WitFoo Appliance software (Docker CE, the WitFoo Agent and related tools) on a
# Red Hat Enterprise Linux 9 or 10 system that you installed and subscribed yourself.
#
# WitFoo does not publish RHEL images. You provide the RHEL system and its subscription; this
# script turns it into a WitFoo Appliance. See RHEL_INSTALL.md for the full guide.
#
#   sudo ./rhel-install.sh --check-only            check the system, change nothing
#   sudo ./rhel-install.sh --role aio-conductor    install, sized and firewalled for that role
#   sudo ./rhel-install.sh --help                  every option
#
# Before running it:
#   1. Install RHEL 9 or 10 with the partition layout in README.md ("Disk Partition Layout").
#   2. Make sure it can install packages: register it with your own Red Hat subscription
#      (sudo subscription-manager register), or use a cloud provider's pay-as-you-go RHEL image.
#
# The script is safe to run again on a system it has already installed: it changes package,
# repository, SELinux labelling and firewall configuration only, and never deletes Docker data.
#
# Every run is logged to /var/log/witfoo-install.log.
set -Eeuo pipefail

fail() { echo "ERROR on line $1 — install aborted. The log is in ${LOG_FILE:-/var/log/witfoo-install.log}." >&2; }
trap 'fail $LINENO' ERR

LOG_FILE=/var/log/witfoo-install.log
SUPPORTED_RHEL_MAJORS="9 10"
DOCKER_DATA_ROOT=/docker

# Package sources and the signing keys this script trusts. Each key is downloaded, checked against
# its fingerprint, and only then imported; a key that does not match stops the install.
DOCKER_REPO_URL=https://download.docker.com/linux/rhel/docker-ce.repo
DOCKER_KEY_URL=https://download.docker.com/linux/rhel/gpg
DOCKER_KEY_FPR=060A61C51B558A7F742B77AAC52FEB6B621E9F35
DOCKER_KEY_FILE=/etc/pki/rpm-gpg/RPM-GPG-KEY-docker-ce
WITFOO_REPO_BASE=https://witfoo-dev.github.io/rpm
WITFOO_KEY_URL=https://witfoo-dev.github.io/rpm/RPM-GPG-KEY-witfoo
WITFOO_KEY_FPR=B4F232755BB72904C6F9B64C734EB6D67F7200ED
WITFOO_KEY_FILE=/etc/pki/rpm-gpg/RPM-GPG-KEY-witfoo

usage() {
  cat <<'USAGE'
Usage: sudo ./rhel-install.sh [options]

Installs Docker CE, the WitFoo Agent (WFA) and related tools on a Red Hat Enterprise Linux 9 or 10
system that you installed yourself and that can install packages from RHEL's BaseOS and AppStream
repositories (your own subscription, a Satellite, or a cloud pay-as-you-go RHEL image).
Then run `sudo wfa configure`.

Options:
  --check-only            Run every check and report. Change nothing (dnf's metadata cache is
                          refreshed to prove the repositories can be reached).
  --role ROLE             The role this appliance will take. Checks CPU and memory against that
                          role's minimums and, when firewalld is running, opens the ports the
                          role serves. ROLE is one of:
                            aio-conductor  Analytics AIO with Conductor
                            aio            Analytics AIO (no Conductor)
                            processing     Analytics Processing Node
                            data           Analytics Data Node
                            conductor      Conductor
                            console        Console
  --no-firewall           Do not change firewalld. The ports each role serves are listed instead.
  --no-update             Skip the full system update (dnf update). Packages the install
                          needs are still installed at their current versions.
  --allow-unsupported-os  Install on a system WitFoo does not support: a RHEL version other than
                          9 or 10, or a rebuild such as Rocky Linux, AlmaLinux or Oracle Linux.
  -y, --yes               Answer yes to every question (for unattended installs).
  -h, --help              Show this help.

The installer never turns firewalld on. If it is running, SSH stays allowed.

Environment (used by automated builds; leave unset for a normal install):
  WFA_VERSION   install exactly this WFA version
  WFA_FLOOR     stop with an error if the installed WFA is older than this

Exit status: 0 on success (or, with --check-only, when no check failed), 1 on failure.
USAGE
}

# ---------------------------------------------------------------------------------------------
# Options

CHECK_ONLY=0
ROLE=""
FIREWALL=1
DO_UPDATE=1
ALLOW_UNSUPPORTED_OS=0
ASSUME_YES=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --check-only) CHECK_ONLY=1 ;;
    --role)
      [ "$#" -ge 2 ] || { echo "--role needs a value; see --help" >&2; exit 1; }
      ROLE="$2"
      shift
      ;;
    --role=*) ROLE="${1#--role=}" ;;
    --no-firewall) FIREWALL=0 ;;
    --no-update) DO_UPDATE=0 ;;
    --allow-unsupported-os) ALLOW_UNSUPPORTED_OS=1 ;;
    -y | --yes) ASSUME_YES=1 ;;
    -h | --help) usage; exit 0 ;;
    *) echo "Unknown option: $1 (see --help)" >&2; exit 1 ;;
  esac
  shift
done

case "$ROLE" in
  "" | aio-conductor | aio | processing | data | conductor | console) ;;
  *) echo "Unknown role: $ROLE (see --help)" >&2; exit 1 ;;
esac

# Optional pins, set by automated builds so every install carries a known WFA. Leave them unset
# on a normal install, which gets the latest WFA.
WFA_VERSION="${WFA_VERSION:-}"
WFA_FLOOR="${WFA_FLOOR:-}"

echo "Verifying that the script is running with root privileges"
if [ "$EUID" -ne 0 ]; then
  echo "Please run as root or with sudo" >&2
  # Was once a bare `exit`, i.e. status 0: a non-root run reported SUCCESS to whatever called it.
  exit 1
fi

# Everything from here on also goes to the log file.
install -d -m 0755 "$(dirname "$LOG_FILE")"
exec > >(tee -a "$LOG_FILE") 2>&1
echo
echo "==> WitFoo RHEL install, $(date -u '+%Y-%m-%d %H:%M:%S UTC')"
if [ "$CHECK_ONLY" = 1 ]; then echo "    --check-only: nothing will be changed"; fi

# ---------------------------------------------------------------------------------------------
# Helpers

WARNINGS=()
FAILURES=()
warn() { WARNINGS+=("$*"); echo "WARNING: $*" >&2; }
check_failed() { FAILURES+=("$*"); echo "FAILED: $*" >&2; }
ok() { echo "  ok: $*"; }

# version_ge A B: true when version A >= version B (numeric, dot-separated).
version_ge() {
  local sorted
  mapfile -t sorted < <(printf '%s\n' "$1" "$2" | sort -V)
  [ "${sorted[0]}" = "$2" ]
}

# confirm "question": yes with --yes; otherwise asks on a terminal. With no terminal and no
# --yes the answer is no, so an unattended run never does something destructive by default.
confirm() {
  [ "$ASSUME_YES" = 1 ] && return 0
  if [ -t 0 ]; then
    local reply
    read -r -p "$1 [y/N] " reply
    case "$reply" in y | Y | yes | YES) return 0 ;; esac
  fi
  return 1
}

# True when systemd is PID 1 (false in a container used for testing).
have_systemd() { [ -d /run/systemd/system ]; }

# Role minimums, as the configuration wizard (`wfa configure`) checks them:
#   logical CPUs, memory GiB (rounded up, as WFA rounds it)
role_minimums() {
  case "$1" in
    aio-conductor) echo "6 28" ;;
    aio) echo "4 20" ;;
    processing) echo "2 8" ;;
    data) echo "2 12" ;;
    conductor) echo "2 8" ;;
    console) echo "1 4" ;;
  esac
}

# Ports each role serves to other systems (port/protocol), opened in firewalld when it is running.
# A Data node serves no web UI.
role_ports() {
  case "$1" in
    conductor) printf '%s\n' 443/tcp 514/tcp 514/udp 6514/tcp 7514/tcp 5044-5045/tcp ;;
    aio-conductor) printf '%s\n' 443/tcp 514/tcp 514/udp 6514/tcp 7514/tcp 5044-5045/tcp 8443/tcp ;;
    aio | processing) printf '%s\n' 443/tcp 8443/tcp ;;
    data) printf '%s\n' 9042/tcp ;;
    console) printf '%s\n' 443/tcp ;;
  esac
}

# Ports the WitFoo Agent itself opens in firewalld's default zone each time it starts, in addition
# to role_ports. It re-adds any port it manages at every start.
wfa_extra_ports() {
  case "$1" in
    conductor) printf '%s\n' 2055/udp ;;
    aio-conductor) printf '%s\n' 2055/udp 8090/tcp ;;
    aio | processing) printf '%s\n' 8090/tcp ;;
    data) printf '%s\n' 443/tcp 7001/tcp ;;
  esac
}

# import_key URL FINGERPRINT FILE: download a signing key, refuse it unless it is exactly one
# primary key with that fingerprint, then save it to FILE and import it into rpm.
import_key() {
  local url="$1" want="$2" dest="$3" tmp gh fprs
  tmp="$(mktemp)"
  gh="$(mktemp -d)"
  curl -fsSL --max-time 60 "$url" -o "$tmp"
  fprs="$(GNUPGHOME="$gh" gpg --batch --quiet --with-colons --show-keys "$tmp" 2>/dev/null |
    awk -F: '$1 == "pub" { want = 1; next } want && $1 == "fpr" { print $10; want = 0 }' || true)"
  rm -rf "$gh"
  if [ "$fprs" != "$want" ]; then
    rm -f "$tmp"
    echo "ERROR: the signing key at $url is not the expected key." >&2
    echo "       expected fingerprint: $want" >&2
    echo "       found:                ${fprs:-no key}" >&2
    echo "       Nothing from that repository was installed. Check for a proxy rewriting downloads, or open a ticket." >&2
    exit 1
  fi
  install -m 0644 "$tmp" "$dest"
  rm -f "$tmp"
  rpm --import "$dest"
  echo "    key ${want} checked and imported (${dest})"
}

# ---------------------------------------------------------------------------------------------
# Preflight checks. A failure here stops the install before anything is changed.

echo
echo "==> Checking this system"

# shellcheck source=/dev/null
. /etc/os-release
PRETTY_NAME="${PRETTY_NAME:-unknown}"
VERSION_ID="${VERSION_ID:-}"
os_major="${VERSION_ID%%.*}"
IS_EL=0
SUPPORTED=1
major_supported() { [[ " $SUPPORTED_RHEL_MAJORS " == *" $os_major "* ]]; }

if [ "${ID:-}" = rhel ]; then
  IS_EL=1
  if major_supported; then
    ok "operating system: ${PRETTY_NAME}"
  elif [ "$ALLOW_UNSUPPORTED_OS" = 1 ]; then
    SUPPORTED=0
    warn "WitFoo supports RHEL 9 and 10; this system is ${PRETTY_NAME}. Continuing, unsupported (--allow-unsupported-os)."
  else
    check_failed "WitFoo supports RHEL 9 and 10; this system is ${PRETTY_NAME}. Use --allow-unsupported-os to install anyway, unsupported."
  fi
elif [[ " rocky almalinux ol centos " == *" ${ID:-none} "* || " ${ID_LIKE:-} " == *" rhel "* || " ${ID_LIKE:-} " == *" centos "* ]]; then
  # A rebuild of RHEL (Rocky Linux, AlmaLinux, Oracle Linux, CentOS Stream). It usually works, but
  # WitFoo supports Red Hat Enterprise Linux on the customer's own subscription.
  IS_EL=1
  if [ "$ALLOW_UNSUPPORTED_OS" = 1 ]; then
    SUPPORTED=0
    warn "this system is ${PRETTY_NAME}, not Red Hat Enterprise Linux. WitFoo supports RHEL 9 and 10 only. Continuing, unsupported (--allow-unsupported-os)."
  else
    check_failed "this system is ${PRETTY_NAME}, not Red Hat Enterprise Linux. WitFoo supports RHEL 9 and 10 on your own subscription. Use --allow-unsupported-os to install anyway, unsupported."
  fi
else
  check_failed "this script is for Red Hat Enterprise Linux 9 or 10; this system is ${PRETTY_NAME}. On Ubuntu 24.04 use ubuntu-install.sh."
fi

arch="$(uname -m)"
if [ "$arch" = x86_64 ]; then
  ok "architecture: x86_64"
else
  check_failed "WitFoo appliances need x86_64; this system is ${arch}."
fi

# Package repositories. Docker CE needs packages from BaseOS and AppStream. They come from your own
# subscription (subscription-manager), a Satellite or mirror, or a cloud provider's RHEL
# repositories on a pay-as-you-go image. This script never registers the system and never handles
# Red Hat credentials.
if [ "$IS_EL" = 1 ]; then
  registered=0
  if command -v subscription-manager >/dev/null 2>&1 && subscription-manager identity >/dev/null 2>&1; then
    registered=1
  fi
  repos="$(dnf -q repolist --enabled 2>/dev/null | tr '[:upper:]' '[:lower:]' || true)"
  have_baseos=0
  have_appstream=0
  grep -q baseos <<<"$repos" && have_baseos=1
  grep -q appstream <<<"$repos" && have_appstream=1
  if [ "$have_baseos" = 1 ] && [ "$have_appstream" = 1 ]; then
    if [ "$registered" = 1 ]; then
      ok "registered with Red Hat; BaseOS and AppStream repositories enabled"
    else
      ok "BaseOS and AppStream repositories enabled (not registered with subscription-manager: a Satellite, mirror or cloud RHEL image)"
    fi
    # Prove the repositories can actually be reached before anything is changed.
    if dnf -q makecache >/dev/null 2>&1; then
      ok "dnf can download from the enabled repositories"
    else
      check_failed "BaseOS and AppStream are enabled, but dnf cannot download from them (dnf makecache failed). Check DNS, outbound HTTPS, any proxy (proxy= in /etc/dnf/dnf.conf) and your subscription or cloud repositories."
    fi
  elif [ "$registered" = 1 ]; then
    check_failed "registered with Red Hat, but the BaseOS and AppStream repositories are not both enabled. Enable them: sudo subscription-manager repos --enable rhel-${os_major}-for-x86_64-baseos-rpms --enable rhel-${os_major}-for-x86_64-appstream-rpms"
  else
    check_failed "no BaseOS and AppStream repositories are enabled, so this system cannot install packages. On RHEL with your own subscription, register it: sudo subscription-manager register. On a cloud pay-as-you-go RHEL image, check that the provider's RHEL repositories are enabled (dnf repolist)."
  fi
fi

# Reach the two package sources this script adds, at this system's major version. A proxy must be
# set in /etc/dnf/dnf.conf (proxy=) and, for curl, in https_proxy. sudo drops https_proxy unless it is
# kept: run the script as  sudo --preserve-env=https_proxy,no_proxy ./rhel-install.sh
if command -v curl >/dev/null 2>&1; then
  for url in "https://download.docker.com/linux/rhel/${os_major}/x86_64/stable/repodata/repomd.xml" \
             "${WITFOO_REPO_BASE}/rhel${os_major}/repodata/repomd.xml"; do
    if curl -fsS -o /dev/null --max-time 20 "$url"; then
      ok "can reach ${url%/repodata/*}/"
    else
      check_failed "cannot reach ${url}. The install downloads Docker CE and the WitFoo Agent from the internet; check DNS, outbound HTTPS and any proxy."
    fi
  done
else
  warn "curl is not installed, so the internet checks were skipped (it is installed below)."
fi

# CPU and memory, against the role's minimums when a role was given. Memory is rounded up to whole
# GiB, as `wfa configure` rounds it.
cpus="$(nproc)"
mem_gib="$(awk '/^MemTotal:/ { printf "%d", ($2 + 1048575) / 1048576 }' /proc/meminfo)"
if [ -n "$ROLE" ]; then
  read -r min_cpu min_mem <<<"$(role_minimums "$ROLE")"
  if [ "$cpus" -ge "$min_cpu" ]; then ok "${cpus} logical CPUs (role ${ROLE} needs ${min_cpu})"
  else warn "${cpus} logical CPUs; role ${ROLE} needs at least ${min_cpu}. \`wfa configure\` checks this again."; fi
  if [ "$mem_gib" -ge "$min_mem" ]; then ok "${mem_gib} GiB memory (role ${ROLE} needs ${min_mem})"
  else warn "${mem_gib} GiB memory; role ${ROLE} needs at least ${min_mem} GiB. \`wfa configure\` checks this again."; fi
else
  ok "${cpus} logical CPUs, ${mem_gib} GiB memory (give --role to check them against a role)"
  if [ "$cpus" -lt 1 ] || [ "$mem_gib" -lt 4 ]; then
    warn "below the smallest role (Console: 1 CPU, 4 GiB memory)."
  fi
fi

# Partition layout. Each of these should be its own volume, so one filling up cannot starve
# the others (README.md, "Disk Partition Layout").
missing_mounts=()
for m in /docker /var/log /var/log/audit /cassandra_commit /data; do
  mountpoint -q "$m" || missing_mounts+=("$m")
done
if [ "${#missing_mounts[@]}" -eq 0 ]; then
  ok "partition layout: /docker, /var/log, /var/log/audit, /cassandra_commit and /data are separate volumes"
else
  warn "these paths are not separate volumes: ${missing_mounts[*]}. WitFoo services will run, but one volume filling up can starve the others. See \"Disk Partition Layout\" in README.md."
fi

# Free space for Docker images, and /data's size against the role's advised disk (advisory only;
# WFA does not enforce disk either).
free_gib() { df -P -BG "$1" 2>/dev/null | awk 'NR == 2 { sub(/G$/, "", $4); print $4 }'; }
docker_dir="$DOCKER_DATA_ROOT"
[ -d "$docker_dir" ] || docker_dir=/
docker_free="$(free_gib "$docker_dir")"
if [ -n "$docker_free" ] && [ "$docker_free" -lt 20 ]; then
  warn "${docker_free} GiB free for Docker images (on ${docker_dir}); allow at least 20 GiB."
fi
case "$ROLE" in
  aio-conductor | aio) min_disk=200 ;;
  processing) min_disk=100 ;;
  data) min_disk=500 ;;
  *) min_disk=0 ;;
esac
if [ "$min_disk" -gt 0 ]; then
  data_dir=/data
  [ -d "$data_dir" ] || data_dir=/
  data_size="$(df -P -BG "$data_dir" 2>/dev/null | awk 'NR == 2 { sub(/G$/, "", $2); print $2 }')"
  if [ -n "$data_size" ] && [ "$data_size" -lt "$min_disk" ]; then
    warn "${data_dir} is ${data_size} GiB; role ${ROLE} should have at least ${min_disk} GiB of disk. Keep /data at least 50% free (EXPAND_DISK.md)."
  fi
fi

# SELinux: reported here and never switched off. When it is enabled, /docker is labelled like
# /var/lib/docker during the install.
SELINUX_MODE=""
if command -v getenforce >/dev/null 2>&1; then
  SELINUX_MODE="$(getenforce 2>/dev/null || true)"
  ok "SELinux: ${SELINUX_MODE:-unknown}"
fi

# Podman and runc conflict with Docker CE and are removed below. If podman holds containers or
# images, removing it is the customer's call.
PODMAN_REMOVE_OK=1
if rpm -q podman >/dev/null 2>&1; then
  podman_items="$( (podman ps -aq 2>/dev/null || true; podman images -q 2>/dev/null || true) | wc -l)"
  if [ "$podman_items" -gt 0 ]; then
    warn "podman is installed and has ${podman_items} containers or images. Docker CE replaces podman, which is removed (its data in /var/lib/containers is left in place)."
    PODMAN_REMOVE_OK=0
  fi
fi

# An existing Docker whose data is somewhere other than /docker would lose sight of its images.
if command -v docker >/dev/null 2>&1 && have_systemd && systemctl -q is-active docker 2>/dev/null; then
  current_root="$(docker info --format '{{.DockerRootDir}}' 2>/dev/null || true)"
  if [ -n "$current_root" ] && [ "$current_root" != "$DOCKER_DATA_ROOT" ]; then
    warn "Docker is already running with its data in ${current_root}. This install moves Docker's data root to ${DOCKER_DATA_ROOT}; existing images and containers there are not moved."
  fi
fi

# Firewall. The installer never turns firewalld on.
FIREWALLD_ACTIVE=0
if have_systemd && systemctl -q is-active firewalld 2>/dev/null && command -v firewall-cmd >/dev/null 2>&1; then
  FIREWALLD_ACTIVE=1
  ok "firewalld is running (default zone: $(firewall-cmd --get-default-zone 2>/dev/null || echo unknown))"
elif have_systemd; then
  ok "firewalld is not running; the installer leaves it off"
fi

if rpm -q wfa >/dev/null 2>&1; then
  ok "WFA $(rpm -q --qf '%{VERSION}' wfa) is already installed; this run updates it"
fi

echo
if [ "${#FAILURES[@]}" -gt 0 ]; then
  echo "==> ${#FAILURES[@]} check(s) failed. Nothing was changed."
  for f in "${FAILURES[@]}"; do echo "  - $f"; done
  exit 1
fi
if [ "$CHECK_ONLY" = 1 ]; then
  echo "==> All checks passed (${#WARNINGS[@]} warning(s)). Nothing was changed (--check-only)."
  exit 0
fi

if [ "$PODMAN_REMOVE_OK" = 0 ]; then
  if ! confirm "Remove podman (its containers and images will no longer run) and continue?"; then
    echo "Stopped before making any change. Re-run with --yes to remove podman, or move its workloads first."
    exit 1
  fi
fi

# ---------------------------------------------------------------------------------------------
# Install

if [ "$DO_UPDATE" = 1 ]; then
  echo "==> Updating the system (dnf update)"
  dnf update -y
else
  echo "==> Skipping the system update (--no-update)"
fi

echo "==> Installing prerequisite packages"
prereq_pkgs=(dnf-plugins-core gnupg2 jq tcpdump wget nano zip unzip)
# RHEL 9 and 10 minimal installs ship curl-minimal, which conflicts with the full curl package.
# Either provides the curl command this script needs, so add curl only when there is none.
command -v curl >/dev/null 2>&1 || prereq_pkgs+=(curl)
dnf install -y "${prereq_pkgs[@]}"

# Remove packages that conflict with Docker CE. `|| true` because removing packages that are
# not installed is not an error here.
echo "==> Removing packages that conflict with Docker CE"
dnf remove -y docker \
              docker-client \
              docker-client-latest \
              docker-common \
              docker-latest \
              docker-latest-logrotate \
              docker-logrotate \
              docker-engine \
              podman \
              runc || true

echo "==> Installing Docker CE"
import_key "$DOCKER_KEY_URL" "$DOCKER_KEY_FPR" "$DOCKER_KEY_FILE"
dnf config-manager --add-repo "$DOCKER_REPO_URL"
# Point the repository at the checked key rather than at the URL it was downloaded from.
sed -i "s#^gpgkey=.*#gpgkey=file://${DOCKER_KEY_FILE}#" /etc/yum.repos.d/docker-ce.repo
dnf install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin

# Docker keeps its data on its own volume. Merge into an existing daemon.json, keeping any other
# setting the customer has (a registry mirror or proxy, for example).
install -d -m 0755 /etc/docker
daemon_json=/etc/docker/daemon.json
DAEMON_CHANGED=0
if [ -s "$daemon_json" ] && jq -e . "$daemon_json" >/dev/null 2>&1; then
  merged="$(jq --arg root "$DOCKER_DATA_ROOT" '. + {"data-root": $root, "storage-driver": "overlay2"}' "$daemon_json")"
  if [ "$merged" != "$(jq . "$daemon_json")" ]; then
    cp -p "$daemon_json" "${daemon_json}.witfoo-$(date -u +%Y%m%dT%H%M%SZ).bak"
    printf '%s\n' "$merged" > "$daemon_json"
    DAEMON_CHANGED=1
    echo "    updated ${daemon_json} (previous copy kept beside it)"
  fi
else
  if [ -s "$daemon_json" ]; then
    cp -p "$daemon_json" "${daemon_json}.witfoo-$(date -u +%Y%m%dT%H%M%SZ).bak"
    warn "${daemon_json} was not valid JSON; replaced it and kept the old copy beside it."
  fi
  DAEMON_CHANGED=1
  cat > "$daemon_json" <<JSON
{
	"data-root": "${DOCKER_DATA_ROOT}",
	"storage-driver": "overlay2"
}
JSON
fi

# SELinux: label /docker exactly as container-selinux labels /var/lib/docker, before Docker uses
# it. The equivalence rule is idempotent; restorecon on a large existing /docker can take minutes.
# (An earlier version ran `setenforce 0`, which never persisted. WitFoo appliances run with SELinux
# enforcing; an exception, if ever needed, belongs in a policy module.)
if [ -n "$SELINUX_MODE" ] && [ "$SELINUX_MODE" != Disabled ]; then
  echo "==> Labelling ${DOCKER_DATA_ROOT} for SELinux (as /var/lib/docker)"
  dnf install -y policycoreutils-python-utils
  [ -d "$DOCKER_DATA_ROOT" ] || mkdir -m 0711 "$DOCKER_DATA_ROOT"
  fcontext_local="$(semanage fcontext -l -C 2>/dev/null || true)"
  if ! grep -q "^${DOCKER_DATA_ROOT} = /var/lib/docker" <<<"$fcontext_local"; then
    semanage fcontext -a -e /var/lib/docker "$DOCKER_DATA_ROOT"
  fi
  echo "    restorecon -R ${DOCKER_DATA_ROOT} (this can take a few minutes on a large volume)"
  restorecon -R "$DOCKER_DATA_ROOT"
fi

systemctl enable docker
# Restart only when the configuration changed: on a running appliance a restart stops every
# WitFoo container for a moment.
if [ "$DAEMON_CHANGED" = 1 ]; then
  systemctl restart docker
else
  systemctl start docker
fi

# Guest tools for the hypervisor, if any. growpart (cloud-utils-growpart) is used by
# expand-disk.sh everywhere. `linux-cloud-tools-*` is an Ubuntu name; hyperv-daemons is RHEL's.
echo "==> Installing guest tools"
guest_pkgs=(cloud-utils-growpart)
virt="$(systemd-detect-virt 2>/dev/null || true)"
case "$virt" in
  microsoft) guest_pkgs+=(hyperv-daemons) ;;
  vmware) guest_pkgs+=(open-vm-tools) ;;
  kvm | qemu) guest_pkgs+=(qemu-guest-agent) ;;
esac
echo "    platform: ${virt:-unknown}; installing: ${guest_pkgs[*]}"
dnf install -y "${guest_pkgs[@]}"

# Bound the log footprint BEFORE anything starts writing.
#
# A RHEL 10 appliance filled a dedicated 5.0 G /var/log to 100%: two rotated /var/log/messages
# archives of 2700 MB and 1996 MB, still uncompressed two months later, because RHEL ships
# `compress` commented out in /etc/logrotate.conf and `dateext` makes a second same-day rotation
# collide and skip. A full /var/log then broke dnf, which blocked the WFA upgrade that would have
# fixed it. See witfoo-dev/analytics#1195.
#
# WFA >= 2.4.16 reconciles this itself on every start; this sets a floor from first boot, before
# WFA is installed, and is idempotent with what WFA writes.
echo "==> Bounding the journal so /var/log cannot fill before WFA takes over"
install -d -m 0755 /etc/systemd/journald.conf.d
cat > /etc/systemd/journald.conf.d/10-witfoo.conf <<'JOURNAL'
# Managed by WitFoo Agent (wfad).
[Journal]
SystemMaxUse=1G
SystemKeepFree=1G
MaxFileSec=1day
Compress=yes
JOURNAL
systemctl restart systemd-journald

# The WitFoo repository is written here, not fetched, so it pins this system's major version,
# checks the signed repository metadata (repo_gpgcheck) and uses the key checked above.
echo "==> Installing the WitFoo Agent (WFA)${WFA_VERSION:+ $WFA_VERSION}"
import_key "$WITFOO_KEY_URL" "$WITFOO_KEY_FPR" "$WITFOO_KEY_FILE"
cat > /etc/yum.repos.d/witfoo.repo <<REPO
[witfoo]
name=WitFoo Repository for RHEL ${os_major} - \$basearch
baseurl=${WITFOO_REPO_BASE}/rhel${os_major}
enabled=1
gpgcheck=1
repo_gpgcheck=1
gpgkey=file://${WITFOO_KEY_FILE}
REPO
dnf install -y "wfa${WFA_VERSION:+-$WFA_VERSION}"
wfa_installed="$(rpm -q --qf '%{VERSION}' wfa)"
if [ -n "$WFA_VERSION" ] && [ "$wfa_installed" != "$WFA_VERSION" ]; then
  echo "ERROR: WFA $WFA_VERSION was requested but $wfa_installed is installed" >&2
  exit 1
fi
if [ -n "$WFA_FLOOR" ] && ! version_ge "$wfa_installed" "$WFA_FLOOR"; then
  echo "ERROR: installed WFA $wfa_installed is below the required floor $WFA_FLOOR" >&2
  exit 1
fi

# Firewall: only when firewalld is already running. SSH stays allowed; with a role, the ports the
# role serves are opened in the default zone.
FIREWALL_DONE=()
if [ "$FIREWALLD_ACTIVE" = 1 ] && [ "$FIREWALL" = 1 ]; then
  zone="$(firewall-cmd --get-default-zone)"
  if ! firewall-cmd --permanent --zone "$zone" --query-service=ssh >/dev/null 2>&1 &&
     ! firewall-cmd --permanent --zone "$zone" --query-port=22/tcp >/dev/null 2>&1; then
    firewall-cmd --permanent --zone "$zone" --add-service=ssh >/dev/null
    FIREWALL_DONE+=(ssh)
  fi
  if [ -n "$ROLE" ]; then
    echo "==> Opening the ${ROLE} ports in firewalld (zone ${zone})"
    while read -r p; do
      firewall-cmd --permanent --zone "$zone" --add-port "$p" >/dev/null
      FIREWALL_DONE+=("$p")
    done < <(role_ports "$ROLE")
  fi
  if [ "${#FIREWALL_DONE[@]}" -gt 0 ]; then
    firewall-cmd --reload >/dev/null
  fi
fi

# ---------------------------------------------------------------------------------------------
# Verify

echo
echo "==> Verifying the install"
rpm -q docker-ce >/dev/null || { echo "ERROR: docker-ce is not installed" >&2; exit 1; }
rpm -q wfa >/dev/null || { echo "ERROR: wfa is not installed" >&2; exit 1; }
ok "docker-ce $(rpm -q --qf '%{VERSION}' docker-ce), wfa ${wfa_installed}"
if have_systemd; then
  if systemctl -q is-active docker; then
    root_now="$(docker info --format '{{.DockerRootDir}}' 2>/dev/null || true)"
    if [ "$root_now" = "$DOCKER_DATA_ROOT" ]; then ok "Docker is running, data in ${DOCKER_DATA_ROOT}"
    else warn "Docker is running but its data root is '${root_now}', not ${DOCKER_DATA_ROOT}."; fi
  else
    warn "Docker is not running. Check: sudo systemctl status docker"
  fi
  if systemctl -q is-enabled wfad 2>/dev/null; then ok "the WFA service (wfad) is enabled"
  else warn "the WFA service (wfad) is not enabled. Check: sudo systemctl status wfad"; fi
fi

# ---------------------------------------------------------------------------------------------
# Summary

echo
echo "Install complete."
echo "  wfa version:  ${wfa_installed}"
echo "  docker data:  ${DOCKER_DATA_ROOT}"
echo "  log:          ${LOG_FILE}"
if [ "$SUPPORTED" = 0 ]; then
  echo "  support:      UNSUPPORTED operating system (${PRETTY_NAME}); installed because of --allow-unsupported-os"
fi
if [ "$FIREWALL" = 0 ] && [ -n "$ROLE" ]; then
  # --no-firewall with a role: list what the role serves, as the help promises.
  echo "  firewalld:    not changed (--no-firewall). The ${ROLE} role serves $(role_ports "$ROLE" | tr '\n' ' ')"
  extra="$(wfa_extra_ports "$ROLE" | tr '\n' ' ')"
  if [ -n "$extra" ]; then
    echo "                When the WitFoo Agent starts, it opens these ports and also ${extra}in firewalld's default zone, if firewalld is running."
  else
    echo "                When the WitFoo Agent starts, it opens these ports in firewalld's default zone, if firewalld is running."
  fi
  case "$ROLE" in
    aio | aio-conductor) echo "                9042/tcp and 8081/tcp are published too; block them in a network firewall." ;;
    processing) echo "                8081/tcp is published too; block it in a network firewall." ;;
  esac
  echo "                To limit which systems can reach these ports, use a network or cloud firewall"
  echo "                (RHEL_INSTALL.md, \"Firewall\")."
elif [ "$FIREWALLD_ACTIVE" = 1 ]; then
  if [ "${#FIREWALL_DONE[@]}" -gt 0 ]; then
    echo "  firewalld:    opened ${FIREWALL_DONE[*]} in the default zone."
  else
    echo "  firewalld:    running; no rules were changed."
  fi
  if [ -n "$ROLE" ]; then
    extra="$(wfa_extra_ports "$ROLE" | tr '\n' ' ')"
    if [ -n "$extra" ]; then
      echo "                When the WitFoo Agent starts it also opens ${extra}and re-adds the ports it manages at every start."
    fi
  else
    echo "                No role was given, so no role ports were opened. The ports each role serves:"
    for r in aio-conductor aio processing data conductor console; do
      echo "                  ${r}: $(role_ports "$r" | tr '\n' ' ')"
    done
  fi
  echo "                To limit which systems can reach these ports, use a network or cloud firewall"
  echo "                (RHEL_INSTALL.md, \"Firewall\")."
fi
if [ "${#WARNINGS[@]}" -gt 0 ]; then
  echo "  warnings:     ${#WARNINGS[@]} (each is above, starting WARNING:)"
fi
echo "  Next: run \`sudo wfa configure\` to choose this appliance's role and register it."
