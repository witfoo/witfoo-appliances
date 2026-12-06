# Install on Red Hat Enterprise Linux 10

WitFoo does not provide Red Hat Enterprise Linux (RHEL) images. To run a WitFoo Appliance on RHEL, you install RHEL 10 yourself, register it with your own Red Hat subscription, and run [`rhel-install.sh`](rhel-install.sh). The script checks the system, installs Docker CE and the WitFoo Agent (WFA), and leaves the appliance ready for `sudo wfa configure`.

This works the same on bare metal, on a VM in any hypervisor, and on a RHEL instance you launch in a cloud account.

## What you need

- **RHEL 10 for x86_64**, with an active Red Hat subscription of your own. The system must be registered with Red Hat (or with your Red Hat Satellite) so it can install packages from the BaseOS and AppStream repositories. The script never registers the system and never asks for Red Hat credentials.
- **CPU, memory and disk** for the role the appliance will take. See [WitFoo Appliance Roles](README.md#witfoo-appliance-roles) and the per-role minimums in the [installation guide](https://docs.witfoo.com/getting-started/installation/#hardware-requirements). `wfa configure` checks them again.
- **The partition layout** in [Disk Partition Layout](README.md#disk-partition-layout): `/docker`, `/var/log`, `/var/log/audit`, `/cassandra_commit` and `/data` each on their own volume, about 280 GB in all. Create it when you install RHEL (step 1 below). It is hard to change afterwards.
- **Outbound HTTPS** from the appliance to `download.docker.com` (Docker CE), `witfoo-dev.github.io` (the WitFoo Agent) and Red Hat's content delivery network or your Satellite. If you use a proxy, set `proxy=` in `/etc/dnf/dnf.conf` and export `https_proxy` before running the script. The script downloads from the internet; for an air-gapped install, [open a ticket](https://witfoo.zendesk.com/hc/en-us/requests/new).

## 1. Install RHEL 10

Install RHEL 10 with the **Minimal Install** or **Server** base environment. On the Installation Destination screen choose **Custom** storage and create the layout below with LVM, or use the kickstart example.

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

## 2. Register the system with your subscription

```bash
sudo subscription-manager register
sudo dnf repolist
```

`dnf repolist` should list the RHEL 10 BaseOS and AppStream repositories. If they are missing, enable them:

```bash
sudo subscription-manager repos \
  --enable rhel-10-for-x86_64-baseos-rpms \
  --enable rhel-10-for-x86_64-appstream-rpms
```

## 3. Check the system

Download the script and run it with `--check-only`. It checks the operating system, the subscription and repositories, internet access, CPU, memory, disk and the partition layout, and **changes nothing**. Name the role the appliance will take so the sizes are checked against it.

```bash
curl -fsSL https://raw.githubusercontent.com/witfoo/witfoo-appliances/main/rhel-install.sh -o rhel-install.sh
chmod +x rhel-install.sh
sudo ./rhel-install.sh --check-only --role aio-conductor
```

Fix anything reported as `FAILED`. A `WARNING` does not stop the install, but read each one.

| Role | `--role` | CPU (min) | Memory (min) | Disk (min) |
| --- | --- | --- | --- | --- |
| Analytics AIO with Conductor | `aio-conductor` | 6 | 28 GB | 200 GB |
| Analytics AIO | `aio` | 4 | 20 GB | 200 GB |
| Analytics Processing Node | `processing` | 2 | 8 GB | 100 GB |
| Analytics Data Node | `data` | 2 | 12 GB | 500 GB |
| Conductor | `conductor` | 2 | 8 GB | — |
| Console | `console` | 1 | 4 GB | — |

## 4. Install

```bash
sudo ./rhel-install.sh --role aio-conductor
```

The script:

1. runs the same checks again and stops, having changed nothing, if one fails;
2. updates the system (`dnf update`; skip it with `--no-update`);
3. removes packages that conflict with Docker CE (`podman`, `runc` and old Docker packages). If podman has containers or images, the script asks first; with no terminal it stops unless you pass `--yes`. Podman's data in `/var/lib/containers` is left in place;
4. installs Docker CE from Docker's RHEL repository, with its data in `/docker`. An existing `/etc/docker/daemon.json` keeps its other settings, and the previous copy is saved beside it;
5. installs the guest tools for your hypervisor (`hyperv-daemons`, `open-vm-tools` or `qemu-guest-agent`) and `cloud-utils-growpart` for expand-disk.sh;
6. caps the systemd journal so `/var/log` cannot fill up;
7. installs the WitFoo Agent from WitFoo's package repository;
8. if firewalld is running, opens the role's ports (see [Firewall](#firewall));
9. checks that Docker and the WitFoo Agent are installed and running, and prints a summary.

SELinux stays as it is. WitFoo appliances run with SELinux enforcing.

Every run is logged to `/var/log/witfoo-install.log`. The script is safe to run again: it never deletes Docker data.

### Options

| Option | What it does |
| --- | --- |
| `--check-only` | Run the checks and report. Change nothing. |
| `--role ROLE` | Check sizes against the role and open its ports in firewalld. `ROLE` is `aio-conductor`, `aio`, `processing`, `data`, `conductor` or `console`. |
| `--netflow` | With `--role conductor` or `aio-conductor`, also open 2055/udp. Turn the NetFlow/IPFIX listener on in the Conductor UI too. |
| `--no-firewall` | Leave firewalld alone. The summary lists the ports to open. |
| `--no-update` | Skip the full system update. |
| `--allow-unsupported-os` | Continue on a RHEL major version other than 10. |
| `-y`, `--yes` | Answer yes to every question, for unattended installs. |
| `-h`, `--help` | Show every option. |

## 5. Configure the appliance

```bash
sudo wfa configure
```

The wizard sets the appliance's role, license, network, certificates and administrator account. See [WFA Configure](https://docs.witfoo.com/getting-started/wfa-configure/), then [First Login](https://docs.witfoo.com/getting-started/first-login/).

## Firewall

RHEL runs firewalld by default. With `--role`, the script opens the role's ports in the default zone to every source:

| Role | Ports |
| --- | --- |
| Every role | 443/tcp (web UI). 22/tcp (SSH) is open in RHEL's default zone already. |
| `conductor`, `aio-conductor` | 514/tcp and 514/udp (syslog), 6514/tcp (syslog over TLS), 7514/tcp (syslog with octet counting), 5044-5045/tcp (Beats), and 2055/udp (NetFlow/IPFIX) with `--netflow` |
| `aio`, `aio-conductor`, `processing` | 8443/tcp (artifacts from Conductors on other hosts) |
| `data` | 9042/tcp (Cassandra, from the other Analytics nodes) |

Narrow each port to the systems that need it. For example, to accept syslog over UDP only from one network:

```bash
sudo firewall-cmd --permanent --remove-port=514/udp
sudo firewall-cmd --permanent --add-rich-rule='rule family="ipv4" source address="10.1.2.0/24" port port="514" protocol="udp" accept'
sudo firewall-cmd --reload
```

In a cloud account, set the same rules in the instance's security group or network firewall.

## Updates

Keep the system registered with your subscription so `dnf` can update it. The WitFoo Agent updates WitFoo's software. To update the operating system and reboot in one step, run `sudo wfa reboot`: it stops the WitFoo services, runs `dnf upgrade -y` and reboots (see [`wfa reboot`](https://docs.witfoo.com/conductor/wfa-cli/#wfa-reboot)).

## RHEL images from March 2026

WitFoo no longer offers RHEL appliance images. If you run an appliance built from the RHEL 10 image published in March 2026, change the `witfooadmin` password if you have not already, and [open a ticket](https://witfoo.zendesk.com/hc/en-us/requests/new) for help moving to a system you install with this guide.
