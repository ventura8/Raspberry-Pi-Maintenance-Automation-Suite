<p align="center">
  <img src="assets/project_logo.png" alt="Raspberry Pi Maintenance Automation Suite Logo">
</p>

[![Script](https://img.shields.io/badge/Script-Shell-blue.svg)](https://github.com/ventura8/Synology-SRM-Bing-Wallpaper-Auto-update) ![Coverage](assets/coverage.svg) [![Quality Gate Status](https://sonarcloud.io/api/project_badges/measure?project=ventura8_Raspberry-Pi-Maintenance-Automation-Suite&metric=alert_status)](https://sonarcloud.io/summary/new_code?id=ventura8_Raspberry-Pi-Maintenance-Automation-Suite)

# **Raspberry Pi Maintenance & Automation Suite**

A collection of Bash scripts for **Debian Trixie, Ubuntu 26.04, Fedora, Rocky Linux, Arch, and Raspberry Pi OS** to automate system updates, application management, firmware maintenance, and Docker maintenance with automated email reporting via Gmail.

> [!IMPORTANT]\
> This project requires a mail transport configured with a Google App Password to send email reports (`msmtp` is preferred on every supported OS, including Debian/Ubuntu/Raspberry Pi OS; `ssmtp` is only used as a legacy fallback when `msmtp` is unavailable or has no usable default account). Standard Gmail passwords will not work due to Google's security policies.

## **🚀 Quick Install (One-Liner)**

Open your terminal and run the following command to install the script automatically:

```bash
wget -qO- https://raw.githubusercontent.com/ventura8/Raspberry-Pi-Maintenance-Automation-Suite/main/install.sh | bash

```

## **📸 Screenshots**

| OS Update                                      | Firmware Update                                            | Docker Cleanup                                           | Pip Update                                       | Pi-Apps Update                                           |
| :--------------------------------------------- | :--------------------------------------------------------- | :------------------------------------------------------- | :----------------------------------------------- | :------------------------------------------------------- |
| ![OS Update Email](assets/os_update_email.png) | ![Firmware Update Email](assets/firmware_update_email.png) | ![Docker Cleanup Email](assets/docker_cleanup_email.png) | ![Pip Update Email](assets/pip_update_email.png) | ![Pi-Apps Update Email](assets/pi_apps_update_email.png) |

## **✨ Features**

- **Interactive Manager UI:** Default UI is **whiptail** (checklist/menu dialogs). The classic text menu is used automatically when whiptail cannot run. Run the installer anytime to view status, toggle tasks, or change schedules. UI strings are English-only via `lib/ui_msg.sh` helpers.
- **Customizable Scheduling**: Interactively choose which tasks to run and when (keep defaults or set custom cron times). Space toggles checklist items; Enter confirms; Esc cancels.
- **Re-Run Capable**: Run the installer again at any time to update scripts, reconfigure email, or change your schedule.
- **Automated Email Reporting**: Receive detailed logs of every maintenance task via `msmtp` (preferred on every OS, paired with `mailutils` on Debian-family systems or `s-nail` on Fedora/RHEL/Rocky/Arch), with `ssmtp` as a legacy fallback when `msmtp` is unavailable or has no usable default account.
- **Intelligent Reboot Detection**: Automatically detects when OS or Firmware updates require a system restart, explains why in the report (packages that requested it, new kernel, or the firmware tool's output), and schedules it safely.
- **Disk Space Reporting**: OS update and Docker cleanup emails show free disk space before and after the run.
- **Full Distribution Updates**: Uses `full-upgrade` to intelligently handle kernel and firmware dependency changes for maximum stability.
- **Modern Python Support**: Bypasses PEP 668 "Externally Managed Environment" restrictions safely for global package updates.
- **Docker Resource Optimization**: Automatically detects and uses `buildx` if available for modern cache pruning; otherwise falls back to legacy builder cleanup.
- **Zero-Touch Maintenance**: Uses non-interactive flags across all scripts to ensure updates never hang waiting for user input.
- **Cross-Platform Support**: Works on Debian/Ubuntu (`apt`), Fedora/Rocky (`dnf`), and Arch (`pacman`). Firmware updates use `rpi-eeprom-update` on Pi hardware and `fwupd` elsewhere.
- **Samsung SSD Firmware Updates**: Automatically detects Samsung NVMe SSDs and updates firmware using LVFS or Samsung's official firmware images.
- **Automatic Dependency Installation**: Critical update scripts automatically check for and install missing system dependencies (like `rpi-eeprom-update`, `fwupd`, `nvme-cli`, and mail transport) to ensure zero-touch maintenance across different environments. The installer also installs `whiptail` for the default setup wizard UI (with automatic text fallback if install fails).
- **Self-Healing Updates**: The suite tracks its own version from the repo `VERSION` file (copied to `.version` on install) and automatically updates all local scripts when a new GitHub release tag is published.
- **Automated Configuration**: The installer handles dependency installation (including `curl`, `msmtp` with `mailutils` (Debian-family) or `s-nail` (Fedora/RHEL/Rocky/Arch) — `ssmtp` only as a legacy fallback when `msmtp` is unavailable or has no usable default account — and `whiptail`), mail configuration, and user aliasing automatically.

## **📄 Script Descriptions**

### **1. System OS Update (`update_pi_os.sh`)**

Automates the standard Raspberry Pi OS maintenance workflow. It refreshes the package list, upgrades all installed software, and removes obsolete dependencies. It uses `full-upgrade` to handle kernel dependencies and automatically detects if a reboot is required, reporting why (packages from `/var/run/reboot-required.pkgs` and any newly installed kernel). Free disk space is reported before and after the upgrade.

- **Commands:** native package manager upgrade (`apt-get full-upgrade` / `dnf upgrade` / `pacman -Syu`).

### **2. Pi Firmware Update (`update_pi_firmware.sh`)**

Checks for and applies updates to the system firmware. On **Raspberry Pi OS**, it targets the bootloader (EEPROM) for Pi 4/5. On **other Linux distributions** (e.g., Xubuntu, Debian), it uses **`fwupd`** to manage firmware updates for supported hardware.

- **Commands:** `rpi-eeprom-update -a` or `fwupdmgr update -y`.

### **3. Python Pip Update (`update_pip.sh`)**

Ensures your global Python environment stays current. It upgrades globally installed packages using the `--break-system-packages` flag and suppresses non-critical deprecation warnings. It intelligently skips the base `pip` upgrade to avoid conflicts with the Debian package manager.

- **Note:** This script is automatically disabled/hidden on non-Raspberry Pi systems to protect desktop environments from potential breakage.

- **Commands:** `pip3 list --outdated`, `pip3 install --upgrade --break-system-packages`.

### **4. Pi-Apps Manager Update (`update_pi_apps.sh`)**

Specifically for users of the Pi-Apps community store. It uses the unified `cli-yes` mode to update the Pi-Apps manager and all installed applications in a single pass, with aggressive log cleanup for readable emails.

- **Commands:** `updater cli-yes`.

### **5. Docker System Cleanup (`docker_cleanup.sh`)**

A cleanup utility for Docker users. It reclaims disk space by removing stopped containers, unused networks, and dangling images. It includes intelligent logic to prune the build cache using the modern `buildx` plugin if installed, falling back to the standard `builder prune` if not. The report shows free disk space before and after cleanup.

- **Commands:** `docker system prune -f --volumes`, `docker buildx prune --force` (or `docker builder prune -f`).

### **6. Samsung SSD Firmware Update (`update_samsung_ssd.sh`)**

Automatically checks for and applies firmware updates for Samsung NVMe SSDs. It uses a two-tier approach:

1. **Primary (LVFS):** Uses `fwupdmgr` to check for updates via the Linux Vendor Firmware Service (Stable Channel).
1. **Fallback (Official Samsung):** If LVFS doesn't detect the SSD, it dynamically scrapes Samsung's official firmware page, downloads the appropriate ISO, extracts the `fumagician` update tool, and applies the firmware.

**Supported Models:** 9100 PRO, 990 PRO/EVO/EVO Plus, 980 PRO/980, 970 EVO Plus/EVO/PRO, 960 PRO/EVO, 950 PRO.

**Safety Note:** This script explicitly uses stable firmware channels only. It does not enable `lvfs-testing` to prevent beta firmware installation.

- **Commands:** `fwupdmgr update -y --no-reboot-check`, `nvme-cli`, `fumagician`.

### **7. Self-Update Service (`update_self.sh`)**

Checks the GitHub repository for a new release. If the latest release tag differs from the locally stored version (from repo `VERSION`), it stages the tagged `install.sh` and `VERSION` in a temporary directory (not `lib/`), exports that tag as `RAW_URL`, then runs the installer non-interactively via `--update` to refresh all scripts from the root-owned install tree / `$RAW_URL`. Sends a success or failure email on completion. Cron jobs redirect stdout and stderr (`>/dev/null 2>&1`) so cron MAILTO does not duplicate those suite emails.

- **Commands:** `curl` (GitHub Releases API), `install.sh --update`.

## **📅 Automation Schedule (Crontabs)**

The installer configures two separate crontabs to ensure proper permissions:

> [!IMPORTANT]\
> Scripts are installed to the **root-owned** directory `/usr/local/lib/pi-maintenance` (`root:root`, `0755` scripts / `0644` libs). Root cron executes them, so they must not live in a user-writable location such as `~/pi-scripts` — otherwise anyone who can write as your login user could replace them and gain root on the next scheduled run. Installs from releases before v1.1.5 (in `~/pi-scripts`) are migrated automatically the next time `install.sh` or the weekly self-update runs: scripts are re-downloaded into the root-owned tree, crontab entries are repointed, and the old user-writable copy is removed — but only if it contains nothing except suite files; a directory holding anything else is left in place (with a notice) and just stops being referenced by cron. The location is fixed: `install.sh` ignores an exported `INSTALL_DIR` (and any `RAW_URL` that is not this repository's `main` branch or a `vX.Y.Z` release tag) so a user-level implant cannot redirect root cron to a user-writable tree or to attacker-hosted code. Older installs in a custom directory still referenced by crontab are migrated like `~/pi-scripts`.

### **Root Crontab (`sudo crontab -e`)**

- **Firmware Update**: 2:00 AM on the 1st of every month.
- **System OS Update**: 3:00 AM every Sunday.
- **Python Pip Update**: 4:00 AM every Sunday.
- **Docker Cleanup**: 4:20 AM every Sunday.
- **Samsung SSD Firmware Update**: 4:30 AM every Sunday.
- **Self-Update Service**: 1:00 AM every Sunday.

### **User Crontab (`crontab -e`)**

- **Pi-Apps Update**: 5:00 AM every Sunday (Runs as local user to maintain file ownership).

## **🔑 Prerequisites**

Before running the installer, you need to generate a Google App Password:

1. Go to your [Google Account Security Settings](https://myaccount.google.com/security).
1. Enable **2-Step Verification** if it is off.
1. Search for **App Passwords** in the search bar.
1. Create a new one (e.g., "Raspberry Pi") and keep the **16-character code** ready.

## **🛠️ Installation & Removal**

### **One-Line Installer**

The installer handles dependency installation (`curl`, `msmtp` with `mailutils` on Debian-family systems or `s-nail` on Fedora/RHEL/Rocky/Arch, and `whiptail` — `ssmtp` only as a legacy fallback when `msmtp` is unavailable or has no usable default account), email configuration, script setup, and crontab scheduling. Run the following command and follow the prompts:

1. Run the installer:

```bash
curl -sSL https://raw.githubusercontent.com/ventura8/Raspberry-Pi-Maintenance-Automation-Suite/main/install.sh | bash
```

1. Follow the on-screen wizard (whiptail by default):
   - The suite **version** (from `VERSION`) is shown immediately in the welcome / manager header.
   - **Continue / Cancel** on welcome (and **Download / Cancel** before scripts are written).
   - **Space** toggles checklist items, **Enter** confirms, **Esc** cancels.
   - Enter your **Gmail Address** and **App Password**.
   - If whiptail is unavailable, the installer automatically falls back to the classic text prompts.

*The script will automatically configure `/etc/msmtprc` (or `/etc/ssmtp/ssmtp.conf` /
`/etc/ssmtp/revaliases` as a legacy fallback if `msmtp` can't be installed or has no usable
default account) to ensure emails are sent correctly and securely.*

### **Changing Settings**

1. The Manager Menu

Once installed, running the command above launches the main interface (whiptail menu by default; text menu if whiptail cannot run):

```bash
   Raspberry Pi Maintenance Suite Manager
   ======================================
   1. Configure Email Settings
   2. View Current Email Config
   3. Manage Tasks & Schedules (Enable/Disable)
   4. Force Update Scripts (from GitHub)
   5. Run Enabled Tasks Now
   6. Uninstall Suite
   0. Exit
```

1. Task Status Manager

Select Option 3 to see a live status dashboard of your scheduled tasks:

```bash
   ID  Task Name            Status     Human Time           Cron Raw  
   ------------------------------------------------------------------------
   1   System OS Update     ENABLED    Weekly Sun @ 03:00   0 3 * * 0  
   2   Firmware Update      ENABLED    Monthly 1 @ 02:00    0 2 1 * *
   3   Python Pip Update    ENABLED    Weekly Sun @ 04:00   0 4 * * 0  
   4   Docker Cleanup       DISABLED   -                    -  
   5   Pi-Apps Update       ENABLED    Weekly Sun @ 05:00   0 5 * * 0
   6   Samsung SSD Update   ENABLED    Weekly Sun @ 04:30   30 4 * * 0
```

### **One-Line Uninstaller**

Removes all scheduled cron jobs and deletes the installation directory.

```bash
curl -sSL https://raw.githubusercontent.com/ventura8/Raspberry-Pi-Maintenance-Automation-Suite/main/uninstall.sh | bash
```

## **🛠️ Manual Installation**

### **1. Install Mail Utilities**

The suite prefers `msmtp` on every OS family because it reliably verifies the SMTP server's TLS
certificate. `ssmtp` does not, and cannot be configured to: Debian/Ubuntu's packaged `ssmtp`
(2.65) doesn't even recognize the `TLS_CA_File` directive shown in the
[legacy fallback section](#legacy--fallback-ssmtp) below, and the binary performs no certificate
validation at all regardless of configuration — there is no `ssmtp.conf` setting that fixes this
on that build. `ssmtp` is unmaintained, and this suite treats `msmtp` as the only mailer capable
of verified TLS, full stop. `tls_trust_file` (used below) has been supported by `msmtp` for a
very long time, but if you're on an unusual/very old build, check `msmtp --version` first.
Install `msmtp` with the command for your distro:

```bash
# Debian / Ubuntu / Raspberry Pi OS
sudo apt-get update
sudo apt-get install msmtp mailutils

# Fedora / RHEL / Rocky Linux
sudo dnf install msmtp s-nail

# Arch Linux
sudo pacman -S msmtp s-nail
```

The suite calls `msmtp` directly and does not install `msmtp-mta` automatically (on Debian/Arch that
package Conflicts with `ssmtp`'s sendmail provider and would remove a working legacy MTA before
credentials can be migrated). If you need a sendmail-compatible `/usr/sbin/sendmail` after msmtp
is configured, install it separately:

```bash
# Debian / Ubuntu / Raspberry Pi OS (optional, post-migration)
sudo apt-get install msmtp-mta

# Arch Linux (optional, post-migration)
sudo pacman -S msmtp-mta
```

### **2. 🔑 Configuration Requirement: Configure msmtp & Gmail**

To allow your Raspberry Pi to send emails, you must configure `/etc/msmtprc` and set up a Google
App Password. The suite's own detection, migration, and "View Current Email Config" logic only
ever inspect `/etc/msmtprc` — a per-user `~/.msmtprc` is not recognized by the suite, even though
a bare `msmtp` invocation outside the suite would fall back to it on its own.

#### **A. Generate a Google App Password**

1. Go to your [Google Account Settings](https://myaccount.google.com/).
1. Navigate to **Security**.
1. Ensure **2-Step Verification** is enabled (this is required).
1. Search for or click on **App Passwords**.
1. Select **Mail** for the app and **Other (Custom name)** for the device (e.g., "Raspberry Pi").
1. Copy the generated **16-character code**.

> [!IMPORTANT]
> Use the 16-character code as the `password` value below, not your normal Gmail password.

#### **B. Edit the msmtp Configuration File**

Open (or create) the `msmtp` configuration file:

```bash
sudo nano /etc/msmtprc
```

Use the following configuration, replacing the placeholders with your actual details. `tls_trust_file`
is the system CA bundle, and its path depends on your distro:

- Debian / Ubuntu / Raspberry Pi OS / Arch: `/etc/ssl/certs/ca-certificates.crt` (shown below)
- Fedora / RHEL / Rocky Linux: `/etc/pki/tls/certs/ca-bundle.crt`

```bash
defaults
auth           on
tls            on
tls_trust_file /etc/ssl/certs/ca-certificates.crt
syslog         LOG_MAIL

account        default
host           smtp.gmail.com
port           587
from           your_email@gmail.com
user           your_email@gmail.com
password       your_16_character_app_password
```

> [!TIP]\
> `syslog LOG_MAIL` routes msmtp's log through the system logger instead of a dedicated
> `/var/log/msmtp.log`, which avoids write-permission issues for non-root invocations and keeps
> recipient/connection details under the same access controls as the rest of the system log.
> Prefer the portable check `journalctl -t msmtp`; on some Debian-family hosts you may also see
> entries under `/var/log/mail.log`, but that path is not guaranteed on every supported OS.

#### **C. Set Secure Permissions**

Since this file contains your app password, it is critical to restrict access:

```bash
# Set ownership to root and the mail group, and add your local user to that group
sudo chown root:mail /etc/msmtprc
sudo chmod 640 /etc/msmtprc
sudo usermod -a -G mail $(whoami)
```

> [!TIP]\
> You may need to log out and back in for the group changes to take effect.

#### **D. Test the msmtp Configuration**

Verify that the email system is working by sending a test message:

```bash
echo "Test text from Raspberry Pi" | msmtp your_email@gmail.com
```

### **Legacy / Fallback: ssmtp**

`ssmtp` is unmaintained and, in its legacy default configuration, does not verify the SMTP
server's TLS certificate at all. It is only kept as a fallback for environments where `msmtp`
cannot be installed or has no usable default account. The suite auto-migrates a legacy
`ssmtp.conf` to `msmtp` on the next mail send, but only when it still holds live credentials
(`AuthUser`/`AuthPass`) and no usable msmtp `account default` already exists — it does not touch
every existing `ssmtp` setup unconditionally. Use `ssmtp` only if `msmtp` is unavailable or has no
usable default account, and don't rely on it for verified delivery: Debian/Ubuntu's packaged
`ssmtp` (2.65) doesn't even recognize `TLS_CA_File` and performs no certificate validation at
all, regardless of configuration — there is no `ssmtp.conf` setting that fixes this on that
build. Reliable certificate-chain-and-hostname verification requires `msmtp`.

#### **A. Install**

`ssmtp` is only packaged on Debian-family systems. On Fedora/RHEL/Rocky and Arch, the suite's
`ssmtp` logical dependency maps to `msmtp` — use the [msmtp install commands](#1-install-mail-utilities)
above instead of trying to install `ssmtp` there.

```bash
# Debian / Ubuntu / Raspberry Pi OS only
sudo apt-get update
sudo apt-get install ssmtp mailutils
```

> [!TIP]
> Refer to `config/examples/ssmtp.conf.example` for the template

#### **B. Edit the Configuration File**

Open the `ssmtp` configuration file:

```bash
sudo nano /etc/ssmtp/ssmtp.conf
```

Use the following configuration, replacing the placeholders with your actual details:

```bash
root=your_email@gmail.com  
mailhub=smtp.gmail.com:587  
AuthUser=your_email@gmail.com  
AuthPass=your_16_character_app_password  
UseSTARTTLS=YES  
UseTLS=YES  
TLS_CA_File=/etc/ssl/certs/ca-certificates.crt  
FromLineOverride=YES  
hostname=raspberrypi
```

> [!IMPORTANT]\
> `ssmtp` completes STARTTLS without validating the peer at all, and your app password can be
> intercepted by anyone able to intercept the connection. `TLS_CA_File` is written above for
> ssmtp builds/forks that recognize it, but it is **not a verified fix**: Debian/Ubuntu's
> packaged `ssmtp` (2.65) doesn't recognize `TLS_CA_File` at all and performs no certificate
> validation whatsoever, regardless of configuration. There is no `ssmtp.conf` setting that
> fixes this on that build — use `msmtp` (above) whenever verified delivery matters, which is
> effectively always.

### **C. Edit the Revaliases File**

Open the `revaliases` configuration file:

```bash
sudo nano /etc/ssmtp/revaliases
```

Use the following configuration, replacing the placeholders with your actual details:

```bash
root:your_email@gmail.com:smtp.gmail.com:587
your_user:your_email@gmail.com:smtp.gmail.com:587
```

#### **D. Set Secure Permissions**

Since this file contains your app password, it is critical to restrict access:\
\# Set ownership to root and the mail group

```bash
sudo chown root:mail /etc/ssmtp/ssmtp.conf
```

\# Allow only root to read/write, and the mail group to read

```bash
sudo chmod 640 /etc/ssmtp/ssmtp.conf
```

\# Add your local user to the mail group

```bash
sudo usermod -a -G mail $(whoami)
```

> [!TIP]\
> You may need to log out and back in for the group changes to take effect.

#### **D. Test the Configuration**

Verify that the email system is working by sending a test message:

```bash
echo "Test text from Raspberry Pi" | mail -s "Test Subject" your_email@gmail.com
```

### **3. Setup Scripts**

Clone this repo and make the scripts executable:

```bash
chmod +x *.sh
```

## **🧪 Developer Quality Gate**

Run these local validation commands in order before opening a PR:

```bash
./scripts/build-and-test.sh --full

# Host fallback (optional):
./tests/format.sh
STRICT_MODE=true ./tests/lint.sh
./tests/run_suite.sh
```

The CI pipeline enforces the same gate sequence in strict mode.

Coverage policy in CI requires both:

- At least 90% overall merged coverage.
- At least 90% coverage for each covered script file.
- Overall complexity must be \<= 15.
- Per-file complexity must be \<= 15.

## **🤖 Agent and Skills Customization**

This repository includes workspace-level Copilot customization for implementation, review, and documentation workflows.

- Global agent guidance: `AGENTS.md` and `.github/copilot-instructions.md`
- Scoped instructions: `.github/instructions/`
- Custom agents: `.github/agents/`
- Reusable skills: `.github/skills/`
- Prompt templates: `.github/prompts/`

For release-ready GitHub description text, see:

- `docs/releases/v1.2.0.md` — current example for this release (prepare with the `prepare-release` skill)
- Future releases: `docs/releases/vX.Y.Z.md` must match the pushed tag / root `VERSION` exactly

Pushing tag `vX.Y.Z` (matching root `VERSION`, after merge to the default branch) runs
`.github/workflows/release.yml`, which creates the GitHub Release using `docs/releases/vX.Y.Z.md`
as the body and that file’s H1 as the title.

## **📅 Manual Automation (Cron Jobs)**

Automation is split between the **Root** user (for system tasks) and your **Local** user (for app-specific tasks).

### **1. Root Crontab (`sudo crontab -e`)**

These scripts manage system-wide software, firmware, and global Python libraries.

```bash
MAILTO="your_email@gmail.com"

# 2:00 AM - Pi Firmware Update (Monthly)
0 2 1 * * /usr/local/lib/pi-maintenance/update_pi_firmware.sh >/dev/null 2>&1

# 3:00 AM - System OS Update  
0 3 * * 0 /usr/local/lib/pi-maintenance/update_pi_os.sh >/dev/null 2>&1

# 4:00 AM - Python Pip Update (Global)
0 4 * * 0 /usr/local/lib/pi-maintenance/update_pip.sh >/dev/null 2>&1

# 4:20 AM - Docker Cleanup  
20 4 * * 0 /usr/local/lib/pi-maintenance/docker_cleanup.sh >/dev/null 2>&1
```

### **2. User Crontab (`crontab -e`)**

This script must run as your normal user because Pi-Apps resides in your home directory. Running this as root could lead to permission conflicts.

```bash
MAILTO="your_email@gmail.com"

# 5:00 AM - Pi-Apps Manager Update  
0 5 * * 0 /usr/local/lib/pi-maintenance/update_pi_apps.sh >/dev/null 2>&1
```

> [!NOTE]\
> Ensure you replace `/usr/local/lib/pi-maintenance/` with the actual absolute path where you stored the scripts. Anything referenced from the **root** crontab must be owned by root and not writable by other users (`sudo chown root:root`, `chmod 755`), or a user-level compromise becomes a root compromise.

## **⚠️ Troubleshooting**

- **Permission Denied:** Ensure you are running system update scripts as root (via cron or sudo). Note that `update_pi_apps.sh` should **not** run as root.
- **Authorization Failed:** If you receive a "535 5.7.8" error, double-check your App Password and ensure 2-Step Verification is active on your Google account.
- **Log Check:** Check `/var/log/syslog` for detailed SSMTP error messages.

## Optional monitoring and local dashboard

[Better Stack monitoring](docs/observability.md) sends maintenance errors and aggregate task analytics by default using project client-ingestion keys. No raw logs, hostnames, email addresses, or persistent user/device identifiers are collected. Opt out persistently with `ENABLED=false` in root-owned `/etc/pi-maintenance/telemetry.conf`, or per run with `DO_NOT_TRACK=1`. Updates preserve the opt-out file. Maintenance failures now retain a nonzero exit status even when email and cleanup succeed.

The optional [local dashboard](webui/README.md) runs as a normal user on loopback, displays status and logs, and starts fixed maintenance tasks. Cron and the Bash installer remain authoritative.

See [v1.2.0 release notes](docs/releases/v1.2.0.md) and the [dependency audit](docs/dependency-updates.md).
