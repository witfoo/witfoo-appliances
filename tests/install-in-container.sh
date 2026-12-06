#!/bin/bash
#
# Run an install script end to end inside a throwaway container and check the result.
#
#   tests/install-in-container.sh <image> <script>
#   tests/install-in-container.sh ubuntu:24.04 ubuntu-install.sh
#   tests/install-in-container.sh almalinux:10 rhel-install.sh
#   tests/install-in-container.sh almalinux:9 rhel-install.sh
#
# The container has no systemd as PID 1, so systemctl is replaced by a stub that succeeds. That
# makes this a test of the package, repository and file steps, not of services starting: it
# proves the script installs WFA and Docker from the live repositories, survives a second run
# pinned to the installed WFA (the image build's mode), keeps existing Docker data, enforces
# WFA_FLOOR, and refuses to run without root. Scripts that take options (rhel-install.sh) are
# also checked for --help, a bad option, --check-only changing nothing, --role, and keeping the
# customer's own settings in an existing /etc/docker/daemon.json. AlmaLinux 9 and 10 stand in for
# RHEL 9 and 10, whose repositories need a subscription; because WitFoo supports only RHEL itself,
# the test first checks that the script refuses a rebuild, then passes --allow-unsupported-os.
#
# Exits non-zero, naming the failed check, if anything is wrong.
set -Eeuo pipefail

if [ "$#" -ne 2 ]; then
  echo "usage: $0 <image> <script>" >&2
  exit 2
fi
image="$1"
script="$2"
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
[ -f "$repo_root/$script" ] || { echo "no such script: $script" >&2; exit 2; }

# -i is required: without it the container's bash reads an empty stdin, runs no checks at all and
# exits 0. The PASS line is therefore also checked from the outside below, so a run that checked
# nothing cannot pass.
out="$(mktemp)"
trap 'rm -f "$out"' EXIT
docker run --rm -i -v "$repo_root:/src:ro" -e SCRIPT="$script" "$image" bash -s <<'IN_CONTAINER' | tee "$out"
set -uo pipefail
fail() { echo "FAIL: $*" >&2; exit 1; }

if command -v dpkg-divert >/dev/null 2>&1; then
  # Package scripts call /usr/bin/systemctl by absolute path. Divert it so a later install of the
  # systemd package lands beside the stub instead of over it.
  dpkg-divert --quiet --local --rename --add /usr/bin/systemctl
  family=deb
else
  dnf -y -q install systemd util-linux shadow-utils >/dev/null
  family=rpm
fi
printf '#!/bin/sh\nexit 0\n' > /usr/bin/systemctl
chmod +x /usr/bin/systemctl

base_args=()
run() { local name="$1"; shift; bash "/src/$SCRIPT" "${base_args[@]}" "$@" > "/tmp/$name.log" 2>&1; echo $?; }
has_options() { grep -q -- "--check-only" "/src/$SCRIPT"; }
show_tail() { echo "--- last lines of $1:"; tail -25 "/tmp/$1.log"; }

if has_options && [ "$family" = rpm ] && [ "$(. /etc/os-release; echo "${ID:-}")" != rhel ]; then
  # WitFoo supports Red Hat Enterprise Linux only: a rebuild must be refused unless the operator
  # opts in, and nothing may be installed by the refusal.
  rc=$(run rebuild --check-only)
  [ "$rc" = 1 ] || { show_tail rebuild; fail "a RHEL rebuild was not refused without --allow-unsupported-os (exit $rc)"; }
  grep -q 'not Red Hat Enterprise Linux' /tmp/rebuild.log || { show_tail rebuild; fail "the rebuild refusal did not say why"; }
  base_args=(--allow-unsupported-os)
fi

if has_options; then
  rc=$(run help --help)
  [ "$rc" = 0 ] || fail "--help exited $rc"
  grep -q -- '--check-only' /tmp/help.log || fail "--help did not describe --check-only"
  rc=$(run badopt --no-such-option)
  [ "$rc" = 1 ] || fail "an unknown option exited $rc, expected 1"
  rc=$(run badrole --role nosuchrole)
  [ "$rc" = 1 ] || fail "an unknown role exited $rc, expected 1"
  rc=$(run checkonly --check-only --role aio-conductor)
  [ "$rc" = 0 ] || { show_tail checkonly; fail "--check-only exited $rc"; }
  grep -q 'Nothing was changed (--check-only)' /tmp/checkonly.log || { show_tail checkonly; fail "--check-only did not report that nothing changed"; }
  if [ "$family" = rpm ]; then
    ! rpm -q docker-ce >/dev/null 2>&1 || fail "--check-only installed docker-ce"
    ! rpm -q wfa >/dev/null 2>&1 || fail "--check-only installed wfa"
  fi
  [ ! -e /etc/docker/daemon.json ] || fail "--check-only wrote /etc/docker/daemon.json"
fi

rc=$(run first)
[ "$rc" = 0 ] || { show_tail first; fail "first run exited $rc"; }
grep -q '^Install complete.' /tmp/first.log || { show_tail first; fail "first run did not reach 'Install complete.'"; }

if [ "$family" = deb ]; then
  installed=$(dpkg-query -W -f='${Version}' wfa 2>/dev/null) || fail "wfa is not installed after the first run"
else
  installed=$(rpm -q --qf '%{VERSION}' wfa 2>/dev/null) || fail "wfa is not installed after the first run"
fi

# Second run: as the image build runs it, pinned to the version just installed. It must keep
# existing Docker data, end on exactly that version, and leave no package hold behind.
install -d /docker
echo keep > /docker/existing-data
if has_options; then
  # A customer's own Docker setting must survive a re-run, and a lost data-root is restored.
  jq 'del(."data-root") + {"registry-mirrors": ["https://mirror.example.invalid"]}' /etc/docker/daemon.json > /tmp/dj && cp /tmp/dj /etc/docker/daemon.json
fi
export WFA_VERSION="$installed" WFA_FLOOR="$installed"
if has_options; then
  rc=$(run second --role aio-conductor --no-update)
else
  rc=$(run second)
fi
unset WFA_VERSION WFA_FLOOR
[ "$rc" = 0 ] || { show_tail second; fail "pinned second run exited $rc"; }
[ -f /docker/existing-data ] || fail "second run deleted existing Docker data"
if has_options; then
  jq -e '."registry-mirrors"[0] == "https://mirror.example.invalid" and ."data-root" == "/docker"' /etc/docker/daemon.json >/dev/null ||
    fail "the second run lost the customer's daemon.json setting or the /docker data root"
  ls /etc/docker/daemon.json.witfoo-*.bak >/dev/null 2>&1 || fail "the second run changed daemon.json without keeping the old copy"
  grep -Eq 'role aio-conductor needs (at least )?6' /tmp/second.log || { show_tail second; fail "--role did not check the role's CPU minimum"; }
  [ -s /var/log/witfoo-install.log ] || fail "no install log at /var/log/witfoo-install.log"
fi
if [ "$family" = deb ]; then
  [ -z "$(apt-mark showhold)" ] || fail "the pinned run left packages on hold: $(apt-mark showhold | tr '\n' ' ')"
fi

# Third run: a floor above any real version must stop the install.
rc=$(WFA_FLOOR=999.0 run floor)
[ "$rc" != 0 ] || fail "a WFA_FLOOR above the installed version did not stop the install"
grep -q "below the required floor 999.0" /tmp/floor.log || { show_tail floor; fail "the floor failure did not say why"; }

useradd -m tester
su tester -s /bin/bash -c "bash /src/$SCRIPT" > /tmp/nonroot.log 2>&1
rc=$?
[ "$rc" = 1 ] || fail "non-root run exited $rc, expected 1"

if [ "$family" = deb ]; then
  wfa_version=$(dpkg-query -W -f='${Version}' wfa 2>/dev/null) || fail "wfa is not installed"
  dpkg-query -W docker-ce >/dev/null 2>&1 || fail "docker-ce is not installed"
else
  wfa_version=$(rpm -q --qf '%{VERSION}' wfa 2>/dev/null) || fail "wfa is not installed"
  rpm -q docker-ce >/dev/null 2>&1 || fail "docker-ce is not installed"
fi
command -v growpart >/dev/null || fail "growpart is not installed (expand-disk.sh needs it)"
grep -q '"data-root": "/docker"' /etc/docker/daemon.json || fail "daemon.json does not set data-root /docker"
grep -q '^SystemMaxUse=1G' /etc/systemd/journald.conf.d/10-witfoo.conf || fail "journald is not bounded"

echo "PASS: $SCRIPT on $(. /etc/os-release; echo "$PRETTY_NAME"): wfa $wfa_version"
grep -E '^WARNING' /tmp/first.log | sed 's/^/  first run: /' || true
IN_CONTAINER

if ! grep -q "^PASS: $script on " "$out"; then
  echo "FAIL: the in-container checks did not report PASS for $script" >&2
  exit 1
fi
