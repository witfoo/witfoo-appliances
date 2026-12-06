# Install WitFoo Software

WitFoo software is deployed to a **WitFoo Appliance**. Follow these three steps to get up and running:

1. **Deploy the Appliance** — Select a deployment target below (hypervisor image, cloud marketplace, or your own Ubuntu 24, RHEL 9 or RHEL 10 system) and launch the instance. For RHEL, see [Install on RHEL 9 or 10](RHEL_INSTALL.md): WitFoo does not provide RHEL images.
2. **Expand Disk as Needed** — If your workload requires additional storage, [expand the disk](EXPAND_DISK.md) before or after setup. This is critical for AIO and Data Node roles — the `/data` partition must stay at least 50% free for database health.
3. **SSH in and run setup** — On a hypervisor image, do the first login on the VM console and set a new password first (see [Default Credentials](#on-prem--hypervisor)). Then connect to the appliance via SSH and run `sudo ./setup.sh` to configure the appliance role. For details on the configuration wizard, see [WFA Configure Documentation](https://docs.witfoo.com/getting-started/wfa-configure/). If setup.sh is not present, run the appropriate commands for your OS:
   - **Ubuntu**: `sudo apt update && sudo apt upgrade -y && sudo wfa configure`
   - **RHEL** (a system you installed with [rhel-install.sh](RHEL_INSTALL.md)): `sudo dnf update -y && sudo wfa configure`
4. **Connect to the Interface** — Open a browser, navigate to the appliance IP, and complete the setup wizard. See [First Login Documentation](https://docs.witfoo.com/getting-started/first-login/).

For full documentation on configuration and use, visit [docs.witfoo.com](https://docs.witfoo.com/).

> **Note:** If you do not have a license key, a 15-day trial license can be automatically generated during setup.

Have questions? [Submit a Ticket](https://witfoo.zendesk.com/hc/en-us/requests/new). Free self-paced training and certification is available at [witfoo.myabsorb.com](https://witfoo.myabsorb.com/).

---

## On-Prem Hypervisor Install Files

The Ubuntu 24 images are version **1.2.1-2** (WitFoo Agent 2.5.10), released December 2026. The [1.2.1-2 release](https://github.com/witfoo/witfoo-appliances/releases/tag/v1.2.1-2) has the same files, their release notes, the checksum file and its signature.

| Platform | Ubuntu24 |
| --- | --- |
| <img src="logos/vmware.png" alt="VMware" width="200"> | [⬇️](https://downloads.witfoo.com/witfoo-appliance-vmware-ubuntu24.zip) OVA |
| <img src="logos/hyper-v.png" alt="Hyper-V" width="200"> | [⬇️](https://downloads.witfoo.com/witfoo-appliance-hyperv-ubuntu24.zip) VHDX + import script |
| <img src="logos/qemu.png" alt="QEMU" width="200"> | [⬇️](https://downloads.witfoo.com/witfoo-appliance-qemu-ubuntu24.zip) QCOW2 |

> **Red Hat Enterprise Linux:** WitFoo does not provide RHEL images. Install RHEL 9 or 10 in your hypervisor with your own Red Hat subscription, then run [rhel-install.sh](rhel-install.sh). See [Install on RHEL 9 or 10](RHEL_INSTALL.md).

### Check your download

Each Ubuntu24 download above is a copy of one file of release 1.2.1-2. The same files are also kept under their release names at `https://downloads.witfoo.com/images/stable/1.2.1-2/`.

| Download | Release file | SHA-256 |
| --- | --- | --- |
| `witfoo-appliance-vmware-ubuntu24.zip` | `witfoo-ubuntu-24-1.2.1-2-ova.ova.zip` | `aaa13ea2b403b857d56eb29ab18eaeb185da2bc4c3480d99ae0d5d567e0fad80` |
| `witfoo-appliance-hyperv-ubuntu24.zip` | `witfoo-ubuntu-24-1.2.1-2-hyperv.vhdx.zip` | `e9f20f35c8edddbd086c6c8d8071ed24b7c60d189f7e97c13395101ed9849e7c` |
| `witfoo-appliance-qemu-ubuntu24.zip` | `witfoo-ubuntu-24-1.2.1-2-qemu.qcow2.zip` | `d20279e3ae8e85731e986f53457a1d1148d2a02d5f3ea73cc5cde98c5cdf63bd` |

Compare a download's SHA-256 with its row: `sha256sum <file>` on Linux, `Get-FileHash -Algorithm SHA256 <file>` in PowerShell (it prints capital letters; the value is the same).

The checksums are signed. `witfoo-1.2.1-2-SHA256SUMS.asc` is a signature over `witfoo-1.2.1-2-SHA256SUMS`, made offline with WitFoo's release signing subkey `94C39A246F971DD8A7E34AF3A5A7705521F7C57A`, a subkey of the key that signs the WitFoo apt repository (primary key fingerprint `4ED2A8EA03F33BCB8063A53E0B7FE04BC9C97018`). To check the signature and then the files, on Linux, in the folder you downloaded the release files to:

```
curl -fsSLO https://downloads.witfoo.com/images/stable/1.2.1-2/witfoo-1.2.1-2-SHA256SUMS
curl -fsSLO https://downloads.witfoo.com/images/stable/1.2.1-2/witfoo-1.2.1-2-SHA256SUMS.asc
curl -fsSL https://witfoo-dev.github.io/apt/gpg -o witfoo.asc
gpg --dearmor < witfoo.asc > witfoo.gpg
gpgv --weak-digest SHA1 --status-fd 1 --keyring ./witfoo.gpg witfoo-1.2.1-2-SHA256SUMS.asc witfoo-1.2.1-2-SHA256SUMS > gpgv.status &&
[ "$(grep -c '^\[GNUPG:\] NEWSIG' gpgv.status)" = 1 ] &&
grep -q '^\[GNUPG:\] GOODSIG ' gpgv.status &&
[ "$(awk '$2 == "VALIDSIG" { print $NF }' gpgv.status)" = 4ED2A8EA03F33BCB8063A53E0B7FE04BC9C97018 ] &&
[ "$(awk '$2 == "VALIDSIG" { print $3 }' gpgv.status)" = 94C39A246F971DD8A7E34AF3A5A7705521F7C57A ] &&
sha256sum -c --ignore-missing witfoo-1.2.1-2-SHA256SUMS
```

The second command is one chain: `sha256sum` runs only after every signature check has passed, so use a file only if it printed `OK` for it. `sha256sum -c` checks files by their release names. For a file saved under its download name, compare its SHA-256 with its line in `witfoo-1.2.1-2-SHA256SUMS` once the chain has checked the signature.

## Hypervisor Instructions

### VMware (OVA)

The VMware download is an OVA for **ESXi 6.5 and above** (virtual hardware version 13, EFI firmware, PVSCSI, VMXNET3; 4 vCPU and 8 GB RAM, the smallest role).

1. Download the `.zip` file, [check it](#check-your-download), and extract the `.ova` file
2. In vSphere Client, select **File → Deploy OVF Template**
3. Browse to the extracted `.ova` file and follow the wizard
4. Assign a network, datastore, and resource pool as needed
5. Before the first power-on, clear **Connect At Power On** on the network adapter (or use an isolated network)
6. Power on the VM, do the first login on the VM console and set a new password ([Default Credentials](#on-prem--hypervisor)), then connect the network adapter

For more information, see [Deploying OVF/OVA Templates](https://techdocs.broadcom.com/us/en/vmware-cis/vsphere/vsphere/8-0/vsphere-virtual-machine-administration-guide-8-0.html)

### Hyper-V (Gen 2)

The Hyper-V download is a VHDX disk with an import script, `Import-WitFooAppliance.ps1`, which creates a **Generation 2** VM with Secure Boot (template "Microsoft UEFI Certificate Authority"). It is not a Hyper-V export, so do not use **Import Virtual Machine**. It needs Windows Server 2016 or later, or Windows 10/11 Pro with Hyper-V.

1. Download the `.zip` file and check it **before you extract it**: `Get-FileHash -Algorithm SHA256 .\witfoo-appliance-hyperv-ubuntu24.zip` must print the SHA-256 in [Check your download](#check-your-download) (in capitals). The import script is not code-signed and runs with `-ExecutionPolicy Bypass`, so this check is what vouches for it.
2. Extract the zip to a local folder: `Expand-Archive -LiteralPath .\witfoo-appliance-hyperv-ubuntu24.zip -DestinationPath C:\WitFooImport`
3. In an elevated (Administrator) PowerShell, in that folder, run the import with the name of an existing virtual switch:
   `powershell.exe -ExecutionPolicy Bypass -File .\Import-WitFooAppliance.ps1 -SwitchName "<your virtual switch>"`
   The defaults are 4 vCPU and 8 GB RAM (the smallest role) and the VM name `WitFoo-Appliance`; `-VMName`, `-ProcessorCount` and `-MemoryStartupBytes` change them (see [WitFoo Appliance Roles](#witfoo-appliance-roles)).
4. Before the first start, disconnect the network: `Disconnect-VMNetworkAdapter -VMName "WitFoo-Appliance"`
5. Start the VM, do the first login on the VM console and set a new password ([Default Credentials](#on-prem--hypervisor)), then reconnect it: `Connect-VMNetworkAdapter -VMName "WitFoo-Appliance" -SwitchName "<your virtual switch>"`. The script's closing message says to SSH in: do the first login on the console instead.

Generation 2 VMs use UEFI firmware. For more information, see [Generation 2 VMs](https://learn.microsoft.com/en-us/windows-server/virtualization/hyper-v/plan/should-i-create-a-generation-1-or-2-virtual-machine-in-hyper-v)

### QEMU/KVM

1. Download the `.zip` file, [check it](#check-your-download), and extract the `.qcow2` disk image
2. Import the image using `virt-manager` or `virsh` (4 vCPU and 8 GB RAM is the smallest role), with its network not yet connected or on an isolated network
3. Power on the VM, do the first login on the VM console and set a new password ([Default Credentials](#on-prem--hypervisor)), then connect it to your network

## Cloud Marketplace Installs

| Platform | Marketplace |
| --- | --- |
| <a href="https://aws.amazon.com/marketplace/search/results?searchTerms=witfoo"><img src="logos/aws.png" alt="AWS" width="200"></a> | [WitFoo Appliance Ubuntu 24 for AWS](https://aws.amazon.com/marketplace/search/results?searchTerms=witfoo) |
| <a href="https://azuremarketplace.microsoft.com/en-us/marketplace/apps?search=witfoo&page=1"><img src="logos/azure.png" alt="Azure" width="200"></a> | [WitFoo Appliance Ubuntu 24 for Azure Cloud](https://azuremarketplace.microsoft.com/en-us/marketplace/apps?search=witfoo&page=1) |
| <a href="https://console.cloud.google.com/marketplace/browse?q=witfoo"><img src="logos/google.png" alt="Google Cloud" width="200"></a> | [WitFoo Appliance Ubuntu 24 for Google Cloud](https://console.cloud.google.com/marketplace/browse?q=witfoo) |

## Bare Metal Install Files

Use these on a physical server, or on a VM or cloud instance you installed yourself.

| Platform | Script | Guide |
| --- | --- | --- |
| Ubuntu 24 | [ubuntu-install.sh](ubuntu-install.sh) | [Installation](https://docs.witfoo.com/getting-started/installation/#option-c-bare-metal) |
| RHEL 9 or 10 | [rhel-install.sh](rhel-install.sh) | [Install on RHEL 9 or 10](RHEL_INSTALL.md): your own RHEL system and Red Hat subscription. Start with `sudo ./rhel-install.sh --check-only`. |

## Appliance Scripts

| Script | Description |
| --- | --- |
| [setup.sh](setup.sh) | Initial appliance configuration wizard — assigns the appliance role |
| [expand-disk.sh](expand-disk.sh) | Expands the `/data` LVM partition after adding disk at the hypervisor/cloud layer |

> **Important:** When installing on bare metal, ensure the [Disk Partition Layout](#disk-partition-layout) is followed before running the install script. The isolated partitions are critical for stable performance and preventing resource contention between services.

---

## WitFoo Appliance Roles

| WitFoo Role | CPU (minimum) | RAM (minimum) | Disk (advised) |
| --- | --- | --- | --- |
| Conductor | 2 CPU | 8GB | — |
| Console | 1 CPU | 4GB | — |
| Analytics AIO with Conductor | 6 CPU | 28GB | 200GB |
| Analytics AIO no Conductor | 4 CPU | 20GB | 200GB |
| Analytics Node | 2 CPU | 8GB | 100GB |
| Data Node | 2 CPU | 12GB | 500GB |

These are the minimums the configuration wizard (`wfa configure`) checks; CPU means logical CPUs. For production, 16 CPU, 32GB RAM and 1TB of disk is recommended ([installation guide](https://docs.witfoo.com/getting-started/installation/#hardware-requirements)).

> **Note:** CPU performance varies significantly across processor architectures. Not all cores are equal — newer processors can handle higher throughput with fewer cores. See [Benchmarks](BENCHMARKS.md) for tested configurations and throughput ratings.

---

## Default Credentials

### On-Prem / Hypervisor

- **Username**: `witfooadmin`
- **Password**: `F00theN0ise!`

The 1.2.1-2 Ubuntu images make you change this password at the first login: enter the password above, then a new one twice. **Do the first login on the hypervisor console, or with the VM on an isolated network. Set the new password, then connect it to your network.** Until the password is changed, anyone who can reach the VM can log in over SSH with the published password. Password login over SSH stays enabled, and `witfooadmin` can use `sudo` without a password.

### Cloud Marketplace

- **Username**: `ubuntu`
- **Authentication**: SSH key (required at launch)

Cloud marketplace appliances do not use a default password. You must provide an SSH key when launching the instance.

### Your Own Ubuntu or RHEL System

A system you install yourself and turn into an appliance with `ubuntu-install.sh` or `rhel-install.sh` has no default WitFoo password: it keeps the users and SSH settings you created when you installed the operating system.

## Expanding Disk

As data is ingested and retained, disk usage will grow — particularly on **Analytics AIO** and **Data Node** roles. Plan for **1TB to 8TB of total disk space per Data Node or AIO node** depending on ingestion volume and retention requirements. It is critical to scale data clusters vertically (expanding disk on existing nodes) or horizontally (adding more Data Nodes). The `/data` partition must remain at least **50% free** to allow database compaction and cleanup to run properly.

See [EXPAND_DISK.md](EXPAND_DISK.md) for step-by-step instructions on expanding disk across all supported hypervisors and cloud platforms.

## Scaling the Data Cluster

> **Not available yet.** In Analytics 1.2.1 / WFA 2.5.10 and earlier, every Data Node runs as a stand-alone database with one copy of its data: Data Nodes do not form a cluster, even if seed addresses are entered. Multi-Data-Node support is planned; this section will be rewritten when it ships.

[DATA_CLUSTER.md](DATA_CLUSTER.md) describes the planned design and is marked not available yet. **Do not follow its steps.**

## Disk Partition Layout

All appliance images use LVM with the following partition layout. On your own RHEL 9 or 10 system, create it when you install RHEL ([Install on RHEL 9 or 10](RHEL_INSTALL.md#1-install-rhel) has a kickstart example). These partitions are critical for stable performance — isolating Docker storage, logs, audit trails, and application data prevents any single volume from starving the others. If building on bare metal, do not skip meeting these minimums.

| Mount Point | Size | Purpose |
| --- | --- | --- |
| /boot | 1GB | Boot partition |
| / | 30GB | Root filesystem |
| /docker | 30GB | Docker data-root |
| /var/log | 5GB | System logs |
| /var/log/audit | 5GB | Audit logs |
| /cassandra_commit | 10GB | Cassandra commit log |
| /data | ~190GB | Application data |

**Total disk size**: ~280GB

## Benchmarks

Different CPU architectures and core counts enable different workloads. Selecting the right processor family and vCPU allocation directly impacts the message throughput a WitFoo appliance can sustain. Newer architectures such as AMD EPYC 9R45 and Intel Xeon Granite Rapids deliver significantly higher per-core performance, allowing smaller instances to handle heavier ingestion rates.

See [BENCHMARKS.md](BENCHMARKS.md) for detailed hardware requirements and tested processor configurations at various throughput levels.

## Resources

| Resource | Access | Notes |
| --- | --- | --- |
| [Documentation](https://docs.witfoo.com/) | Open | All WitFoo Product, API, MCP, and User Documentation |
| [Discussions](https://github.com/witfoo/witfoo-appliances/discussions) | GitHub Account | Public conversations on WitFoo Products |
| [Downloads](https://github.com/witfoo/witfoo-appliances) | Open | Download or Launch WitFoo Appliances |
| [Release Notes](https://github.com/witfoo/release-notes) | Open | WitFoo product release notes and changelogs |
| [Demo](https://demo.witfoo.com) | Open | Live demo of WitFoo Analytics Platform |
| [Open Ticket](https://witfoo.zendesk.com/hc/en-us/requests/new) | Open | Open a (private) ticket with the WitFoo team. Can be product or business related. |
| [Training](https://witfoo.myabsorb.com/) | Free Registration (click Sign Up) | Official WitFoo training courses for users, engineers, and partners. Include WitFoo Certifications (upon passing exams.) |
| [LinkedIn](https://www.linkedin.com/company/witfoo) | Open | Public Updates and Social Engagement |
| [Videos](https://vimeo.com/witfoo) | Open | WitFoo Public videos (training and marketing) |
| [WWW](https://www.witfoo.com) | Open | WitFoo official website |
