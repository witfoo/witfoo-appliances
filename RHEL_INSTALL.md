# Install on Red Hat Enterprise Linux 9 or 10

WitFoo does not provide Red Hat Enterprise Linux (RHEL) images. To run a WitFoo Appliance on RHEL, you install RHEL 9 or 10 yourself, on your own Red Hat subscription, and run [`rhel-install.sh`](rhel-install.sh). The script checks the system, installs Docker CE and the WitFoo Agent (WFA), and leaves the appliance ready for `sudo wfa configure`.

This works the same on bare metal, on a VM in any hypervisor, and on a RHEL instance you launch in a cloud account.

## What you need

- **RHEL 9 or RHEL 10 for x86_64** that can install packages from RHEL's BaseOS and AppStream repositories. Those come from your own Red Hat subscription (`subscription-manager register`), your Red Hat Satellite, or, on a cloud provider's pay-as-you-go RHEL image, the provider's RHEL repositories. The script never registers the system and never asks for Red Hat credentials.
- **Red Hat Enterprise Linux itself.** Rebuilds such as Rocky Linux, AlmaLinux and Oracle Linux are not supported: the script stops on them unless you pass `--allow-unsupported-os`, and an install made that way is unsupported.
- **CPU, memory and disk** for the role the appliance will take: see the table in [step 3](#3-check-the-system). `wfa configure` checks CPU and memory again.
- **The partition layout** in [Disk Partition Layout](README.md#disk-partition-layout): `/docker`, `/var/log`, `/var/log/audit`, `/cassandra_commit` and `/data` each on their own volume, about 280 GB in all. Create it when you install RHEL (step 1 below). It is hard to change afterwards.
- **Outbound HTTPS** from the appliance to `download.docker.com` (Docker CE), `witfoo-dev.github.io` (the WitFoo Agent) and Red Hat's content delivery network, your Satellite, or your cloud provider's RHEL repositories. If you use a proxy, set `proxy=` in `/etc/dnf/dnf.conf`, export `https_proxy` (and `no_proxy` if you need it; lowercase names, as `sudo` keeps only those), and run the script with `sudo --preserve-env=https_proxy,no_proxy ./rhel-install.sh`: `sudo` drops those variables otherwise, and the script's reachability check fails. The script downloads from the internet; for an air-gapped install, [open a ticket](https://witfoo.zendesk.com/hc/en-us/requests/new).

The script creates no user and sets no WitFoo password: you log in with the admin account you created when you installed RHEL. Any account that can use `sudo` can run `wfa`.

## 1. Install RHEL

Install RHEL 9 or 10 with the **Minimal Install** or **Server** base environment. On the Installation Destination screen choose **Custom** storage and create the layout below with LVM, or use the kickstart example.

| Mount point | Size | Purpose |
| --- | --- | --- |
| `/boot` | 1 GB | Boot partition (plus `/boot/efi` on UEFI systems) |
| `/` | 30 GB | Root filesystem |
| `/docker` | 30 GB | Docker data |
| `/var/log` | 5 GB | System logs |
| `/var/log/audit` | 5 GB | Audit logs |
| `/cassandra_commit` | 10 GB | Cassandra commit log |
| `/data` | the rest (about 190 GB or more) | Application data |

Put `/data` last in the volume group, so [expand-disk.sh](EXPAND_DISK.md) can grow it when you add disk later. XFS (the RHEL default) and ext4 both work.

### Kickstart example

For an unattended RHEL install, this partitioning section creates the layout on the first disk. Adapt the disk selection to your hardware; it **erases** the disk it uses.

```text
ignoredisk --only-use=sda
zerombr
clearpart --all --initlabel --drives=sda
reqpart --add-boot
part pv.01 --fstype=lvmpv --size=1 --grow --ondisk=sda
volgroup vg_witfoo pv.01
logvol /                 --vgname=vg_witfoo --name=lv_root   --fstype=xfs --size=30720
logvol /docker           --vgname=vg_witfoo --name=lv_docker --fstype=xfs --size=30720
logvol /var/log          --vgname=vg_witfoo --name=lv_log    --fstype=xfs --size=5120
logvol /var/log/audit    --vgname=vg_witfoo --name=lv_audit  --fstype=xfs --size=5120
logvol /cassandra_commit --vgname=vg_witfoo --name=lv_commit --fstype=xfs --size=10240
logvol /data             --vgname=vg_witfoo --name=lv_data   --fstype=xfs --size=1 --grow
```

`reqpart --add-boot` creates `/boot` and, on UEFI systems, `/boot/efi`.

## 2. Make sure the system can install packages

On RHEL with your own subscription, register it:

```bash
sudo subscription-manager register
sudo dnf repolist
```

`dnf repolist` should list the BaseOS and AppStream repositories. If they are missing, enable them (use `rhel-9-...` on RHEL 9):

```bash
sudo subscription-manager repos \
  --enable rhel-10-for-x86_64-baseos-rpms \
  --enable rhel-10-for-x86_64-appstream-rpms
```

On a cloud provider's pay-as-you-go RHEL image, do not register: the provider's RHEL repositories are already enabled. Check with `sudo dnf repolist`.

## 3. Check the system

Download the script and run it with `--check-only`. It checks the operating system, the repositories (and that dnf can download from them), internet access to Docker's and WitFoo's repositories, CPU, memory, disk and the partition layout, and **changes nothing** (it only refreshes dnf's metadata cache). Name the role the appliance will take so the sizes are checked against it.

```bash
curl -fsSL https://raw.githubusercontent.com/witfoo/witfoo-appliances/main/rhel-install.sh -o rhel-install.sh
chmod +x rhel-install.sh
sudo ./rhel-install.sh --check-only --role aio-conductor
```

Fix anything reported as `FAILED`. A `WARNING` does not stop the install, but read each one.

| Role | `--role` | CPU (min) | Memory (min) | Disk (advised) |
| --- | --- | --- | --- | --- |
| Analytics AIO with Conductor | `aio-conductor` | 6 | 28 GB | 200 GB |
| Analytics AIO | `aio` | 4 | 20 GB | 200 GB |
| Analytics Processing Node | `processing` | 2 | 8 GB | 100 GB |
| Analytics Data Node | `data` | 2 | 12 GB | 500 GB |
| Conductor | `conductor` | 2 | 8 GB | — |
| Console | `console` | 1 | 4 GB | — |

CPU means logical CPUs. Memory is counted in whole GB, rounded up, as `wfa configure` counts it.

## 4. Install

```bash
sudo ./rhel-install.sh --role aio-conductor
```

The script:

1. runs the same checks again and stops, having changed nothing, if one fails;
2. updates the system (`dnf update`; skip it with `--no-update`);
3. removes packages that conflict with Docker CE (`podman`, `runc` and old Docker packages). If podman has containers or images, the script asks first; with no terminal it stops unless you pass `--yes`. Podman's data in `/var/lib/containers` is left in place;
4. downloads Docker's and WitFoo's package signing keys and checks each against its published fingerprint before trusting it. A key that does not match stops the install. WitFoo's repository is written with signed-metadata checking (`repo_gpgcheck=1`) and pinned to your RHEL major version;
5. installs Docker CE from Docker's RHEL repository, with its data in `/docker`. An existing `/etc/docker/daemon.json` keeps its other settings, and the previous copy is saved beside it;
6. when SELinux is enabled, labels `/docker` the way SELinux labels Docker's default location, `/var/lib/docker`. The SELinux mode is not changed;
7. installs the guest tools for your hypervisor (`hyperv-daemons`, `open-vm-tools` or `qemu-guest-agent`) and `cloud-utils-growpart` for expand-disk.sh;
8. caps the systemd journal so `/var/log` cannot fill up;
9. installs the WitFoo Agent from WitFoo's package repository;
10. if firewalld is running, keeps SSH allowed and opens the ports the role serves (see [Firewall](#firewall)). The script never turns firewalld on;
11. checks that Docker and the WitFoo Agent are installed and running, and prints a summary.

Every run is logged to `/var/log/witfoo-install.log`. The script is safe to run again: it never deletes Docker data.

### Options

| Option | What it does |
| --- | --- |
| `--check-only` | Run the checks and report. Change nothing. |
| `--role ROLE` | Check CPU and memory against the role and open the ports it serves in firewalld. `ROLE` is `aio-conductor`, `aio`, `processing`, `data`, `conductor` or `console`. |
| `--no-firewall` | The installer leaves firewalld alone; the WitFoo Agent still opens its ports when it starts (see [Firewall](#firewall)). The summary lists the ports each role serves. |
| `--no-update` | Skip the full system update. |
| `--allow-unsupported-os` | Install on a system WitFoo does not support: a RHEL version other than 9 or 10, or a rebuild such as Rocky Linux, AlmaLinux or Oracle Linux. |
| `-y`, `--yes` | Answer yes to every question, for unattended installs. |
| `-h`, `--help` | Show every option. |

## 5. Configure the appliance

```bash
sudo wfa configure
```

The wizard sets the appliance's role, license, network, certificates and administrator account. See [WFA Configure](https://docs.witfoo.com/getting-started/wfa-configure/), then [First Login](https://docs.witfoo.com/getting-started/first-login/).

## Firewall

The installer never turns firewalld on. If firewalld is running, the installer keeps SSH allowed and, with `--role`, opens the ports the role serves in the default zone:

| Role | Ports the installer opens |
| --- | --- |
| `console` | 443/tcp (web UI) |
| `conductor` | 443/tcp (web UI), 514/tcp and 514/udp (syslog), 6514/tcp (syslog over TLS), 7514/tcp (syslog with octet counting), 5044-5045/tcp (Beats) |
| `aio-conductor` | the `conductor` ports, plus 8443/tcp (artifacts from Conductors on other hosts) |
| `aio`, `processing` | 443/tcp (web UI), 8443/tcp (artifacts from Conductors on other hosts) |
| `data` | 9042/tcp (Cassandra, from the other Analytics nodes). A Data node serves no web UI. |

Each time the WitFoo Agent starts, it also opens ports in firewalld's default zone itself, and it adds back any of its ports that were removed:

| Role | Also opened by the WitFoo Agent |
| --- | --- |
| `conductor`, `aio-conductor` | 2055/udp (NetFlow and IPFIX), whether or not the listener is turned on in the Conductor UI |
| `aio`, `aio-conductor`, `processing` | 8090/tcp |
| `data` | 443/tcp, 7001/tcp |

Docker also publishes some ports on every network interface that neither the installer nor the WitFoo Agent opens in firewalld. No other system needs them:

| Role | Published by Docker, not opened in firewalld |
| --- | --- |
| `aio`, `aio-conductor` | 9042/tcp (Cassandra, used only by the appliance's own services), 8081/tcp (the web UI and API over plain HTTP, beside 443/tcp; published when the web UI uses HTTPS, the default) |
| `processing` | 8081/tcp (as above) |
| `conductor` | 3000/tcp (Grafana), only when local metrics is turned on |

Block these ports in your network firewall or security group. When MCP exposure is turned on, `aio`, `aio-conductor` and `processing` also publish 8444/tcp on every IPv4 address: allow it only from the MCP clients that use it.

To limit which systems can reach these ports, use a network firewall or your cloud provider's security group. Do not rely on removing ports or adding source rules in firewalld: the WitFoo Agent adds its ports back when it starts, and firewalld's zone rules may not apply to ports that Docker publishes for containers.

## Updates

Keep the system able to install packages, through your subscription or your cloud provider, so `dnf` can update it. The WitFoo Agent updates WitFoo's software. To update the operating system and reboot in one step, run `sudo wfa reboot`: it stops the WitFoo services, runs `dnf upgrade -y` and reboots (see [`wfa reboot`](https://docs.witfoo.com/conductor/wfa-cli/#wfa-reboot)).

## RHEL images from March 2026

WitFoo no longer offers RHEL appliance images, and the images published in March 2026 have been withdrawn. The best course is to move to a RHEL system you install with this guide; [open a ticket](https://witfoo.zendesk.com/hc/en-us/requests/new) for help.

Every appliance made from one of those images shares the same SSH host keys, machine ID and host name. Until you move, run these commands on each one, **on the VM console, not over SSH** (the SSH host keys change). Change the `witfooadmin` password first if you have not already.

```bash
sudo hostnamectl set-hostname <a-name-unique-to-this-vm>
sudo rm -f /etc/ssh/ssh_host_*
sudo rm -f /etc/machine-id && sudo systemd-machine-id-setup
sudo systemctl stop wfad wfad-helper docker.socket docker; sudo rm -f /docker/engine-id
sudo reboot
```

At boot, SSH creates new host keys and Docker a new engine ID. The appliance's WitFoo identity and license do not change. Expect:

- SSH clients to warn that the host key changed;
- the WitFoo services to be stopped from the `systemctl stop` line until the reboot completes;
- possibly a new IP address, if your DHCP reservation is keyed on the client ID rather than the MAC address.
