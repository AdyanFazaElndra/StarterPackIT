#!/bin/bash
set -e

export DEBIAN_FRONTEND=noninteractive
DISTRO_TITLE="TI-Lite Ubuntu 24.04 LTS"
ISO_NAME="TI-Lite-Ubuntu-24.04-amd64.iso"
WORKDIR="$(pwd)/work"
DL_DIR="$WORKDIR/downloads"
CHROOT="$WORKDIR/chroot"
IMAGE="$WORKDIR/image"

log_phase() {
  printf '\n======================================================================\n'
  printf '  %s\n' "$1"
  printf '======================================================================\n'
}

fail_host() {
  printf 'GAGAL: %s\n' "$1" >&2
  exit 1
}

log_phase "[1/9] Menyiapkan perkakas perakit ISO di server host"
apt-get update
apt-get install -y curl git ca-certificates debootstrap squashfs-tools xorriso \
  grub-pc-bin grub-efi-amd64-bin mtools dosfstools coreutils

rm -rf "$WORKDIR"
mkdir -p "$DL_DIR" "$CHROOT" "$IMAGE/casper" "$IMAGE/boot/grub" "$IMAGE/.disk"

log_phase "[2/9] Mengunduh & memvalidasi paket aplikasi eksternal di host"
UA_STR="Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"

fetch_deb() {
  local out_file="$1"
  local url="$2"
  rm -f "$out_file"
  if curl -fL --retry 4 --retry-delay 5 --connect-timeout 30 -A "$UA_STR" "$url" -o "$out_file"; then
    if dpkg-deb -I "$out_file" >/dev/null 2>&1; then
      return 0
    fi
  fi
  rm -f "$out_file"
  return 1
}

echo "-> Mengunduh Visual Studio Code..."
fetch_deb "$DL_DIR/vscode.deb" "https://code.visualstudio.com/sha/download?build=stable&os=linux-deb-x64" || \
  fail_host "Unduhan Visual Studio Code gagal."

echo "-> Mengunduh Free Download Manager..."
fetch_deb "$DL_DIR/fdm.deb" "https://files2.freedownloadmanager.org/6/latest/freedownloadmanager.deb" || \
fetch_deb "$DL_DIR/fdm.deb" "https://dn3.freedownloadmanager.org/6/latest/freedownloadmanager.deb" || \
  fail_host "Unduhan Free Download Manager gagal."

echo "-> Menyiapkan Cisco Packet Tracer..."
LOCAL_PT_DEB=$(ls -1 *Packet*Tracer*.deb *packettracer*.deb 2>/dev/null | head -n 1 || true)
if [ -n "$LOCAL_PT_DEB" ] && [ -f "$LOCAL_PT_DEB" ] && dpkg-deb -I "$LOCAL_PT_DEB" >/dev/null 2>&1; then
  cp "$LOCAL_PT_DEB" "$DL_DIR/packettracer.deb"
elif [ -n "${PACKET_TRACER_URL:-}" ]; then
  fetch_deb "$DL_DIR/packettracer.deb" "$PACKET_TRACER_URL" || \
    fail_host "Unduhan Cisco Packet Tracer dari PACKET_TRACER_URL gagal."
else
  fetch_deb "$DL_DIR/packettracer.deb" "https://archive.org/download/packettracer900/CiscoPacketTracer_900_Ubuntu_64bit.deb" || \
  fetch_deb "$DL_DIR/packettracer.deb" "https://archive.org/download/cpt822/CiscoPacketTracer822_amd64_signed.deb" || \
  fetch_deb "$DL_DIR/packettracer.deb" "https://archive.org/download/cisco-packet-tracer-822-amd-64-signed_202405/CiscoPacketTracer822_amd64_signed.deb" || \
    fail_host "Semua mirror Cisco Packet Tracer gagal diunduh."
fi

echo "-> Mengunduh tema jendela modern (GTK & Cursor murni tanpa ikon Apple)..."
git clone --depth=1 https://github.com/vinceliuice/WhiteSur-gtk-theme.git "$DL_DIR/WhiteSur-gtk-theme" || true
git clone --depth=1 https://github.com/vinceliuice/WhiteSur-cursors.git "$DL_DIR/WhiteSur-cursors" || true

log_phase "[3/9] Membangun sistem dasar Ubuntu 24.04 LTS Noble (debootstrap)"
debootstrap --arch=amd64 --variant=minbase noble "$CHROOT" http://archive.ubuntu.com/ubuntu/

mkdir -p "$CHROOT/tmp/downloads" "$CHROOT/usr/share/backgrounds"
tr -d '\r' < packages.txt > "$CHROOT/tmp/packages.txt"
mv "$DL_DIR"/* "$CHROOT/tmp/downloads/"

for wp in wallpaper.jpg wallpaper.png wallpaper.jpg.png; do
  if [ -f "$wp" ]; then
    cp "$wp" "$CHROOT/usr/share/backgrounds/ti-lite-wallpaper.jpg"
    chmod 644 "$CHROOT/usr/share/backgrounds/ti-lite-wallpaper.jpg"
    break
  fi
done

rm -f "$CHROOT/etc/resolv.conf"
printf "nameserver 8.8.8.8\nnameserver 1.1.1.1\n" > "$CHROOT/etc/resolv.conf"

cat << 'EOF' > "$CHROOT/etc/apt/sources.list"
deb http://archive.ubuntu.com/ubuntu/ noble main restricted universe multiverse
deb http://archive.ubuntu.com/ubuntu/ noble-updates main restricted universe multiverse
deb http://archive.ubuntu.com/ubuntu/ noble-security main restricted universe multiverse
EOF

mount --bind /dev "$CHROOT/dev"
mount --bind /dev/pts "$CHROOT/dev/pts"
mount -t proc proc "$CHROOT/proc"
mount -t sysfs sysfs "$CHROOT/sys"

cleanup() {
  umount -lf "$CHROOT/dev/pts" "$CHROOT/dev" "$CHROOT/proc" "$CHROOT/sys" 2>/dev/null || true
}
trap cleanup EXIT

log_phase "[4/9] Mengonfigurasi sistem operasi di dalam chroot terisolasi"
chroot "$CHROOT" /usr/bin/env -i \
  HOME=/root \
  USER=root \
  LOGNAME=root \
  TERM=xterm \
  PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
  DEBIAN_FRONTEND=noninteractive \
  LC_ALL=C \
  /bin/bash -e << 'CHROOT_EOF'

fix_dns() {
  rm -f /etc/resolv.conf
  printf "nameserver 8.8.8.8\nnameserver 1.1.1.1\n" > /etc/resolv.conf
}

die_chroot() {
  printf 'GAGAL [CHROOT]: %s\n' "$1" >&2
  exit 1
}

cat << 'POLRC_EOF' > /usr/sbin/policy-rc.d
#!/bin/sh
exit 101
POLRC_EOF
chmod 755 /usr/sbin/policy-rc.d

fix_dns

echo "ti-lite-ubuntu" > /etc/hostname
cat << 'HOSTS_EOF' > /etc/hosts
127.0.0.1 localhost
127.0.1.1 ti-lite-ubuntu
HOSTS_EOF

echo "=== [Chroot 1/6] Instalasi kernel, systemd, casper & Firefox .deb ==="
apt-get update
apt-get install -y ca-certificates gnupg curl debconf-utils \
  software-properties-common linux-generic casper systemd-sysv netplan.io

fix_dns

echo "wireshark-common wireshark-common/install-setuid boolean true" | debconf-set-selections
echo "lightdm shared/default-x-display-manager select lightdm" | debconf-set-selections

add-apt-repository -y ppa:mozillateam/ppa
cat << 'PIN_EOF' > /etc/apt/preferences.d/mozilla-firefox
Package: *
Pin: release o=LP-PPA-mozillateam
Pin-Priority: 1001
PIN_EOF

apt-get update
apt-get install -y firefox

echo "=== [Chroot 2/6] Instalasi seluruh daftar paket sistem & tuning kernel ==="
grep -vE '^\s*(#|$)' /tmp/packages.txt | xargs apt-get install -y

fix_dns

apt-get purge -y unity-greeter light-locker xfce4-screensaver 2>/dev/null || true

sed -i 's/^# *en_US.UTF-8/en_US.UTF-8/' /etc/locale.gen
locale-gen
update-locale LANG=en_US.UTF-8

if [ -f /etc/os-release ] && ! grep -q '^VARIANT_ID=' /etc/os-release; then
  cat << 'OSREL_EOF' >> /etc/os-release
VARIANT="TI-Lite Edition"
VARIANT_ID="ti-lite"
OSREL_EOF
fi
printf 'TI-Lite Ubuntu 24.04 LTS \\n \\l\n\n' > /etc/issue
printf 'TI-Lite Ubuntu 24.04 LTS\n' > /etc/issue.net

mkdir -p /etc/sysctl.d /etc/apparmor.d /etc/sudoers.d
cat << 'SYSCTL_EOF' > /etc/sysctl.d/99-ti-lite-system.conf
kernel.apparmor_restrict_unprivileged_userns = 0
vm.swappiness = 100
vm.vfs_cache_pressure = 50
fs.inotify.max_user_watches = 524288
SYSCTL_EOF

cat << 'SUDO_EOF' > /etc/sudoers.d/90-ti-lite
Defaults lecture="never"
Defaults passwd_tries=3
SUDO_EOF
chmod 440 /etc/sudoers.d/90-ti-lite
visudo -cf /etc/sudoers.d/90-ti-lite >/dev/null

if [ -f /etc/login.defs ]; then
  if grep -q '^HOME_MODE' /etc/login.defs; then
    sed -i 's/^HOME_MODE.*/HOME_MODE\t0700/' /etc/login.defs
  else
    printf '\nHOME_MODE\t0700\n' >> /etc/login.defs
  fi
fi

cat << 'TI_INFO_EOF' > /usr/local/bin/ti-info
#!/bin/bash
ROLE_NAME="USER"
STORAGE_MODE="Live Session"
SUDO_STATE="Dibatasi (Non-Sudo)"

if [ "$(id -u)" -eq 0 ] || id -nG 2>/dev/null | grep -qw "sudo"; then
  ROLE_NAME="ADMIN (Administrator)"
  SUDO_STATE="Penuh (sudo aktif)"
elif [ "${USER:-}" = "guest" ]; then
  ROLE_NAME="GUEST (Tamu Terbatas)"
else
  ROLE_NAME="USER (Praktikan Standar)"
fi

if [ "${USER:-}" = "guest" ]; then
  STORAGE_MODE="RAM Sementara (Otomatis Reset Saat Restart)"
elif mountpoint -q "$HOME" 2>/dev/null || grep -q " /mnt/ti-persist " /proc/mounts 2>/dev/null; then
  STORAGE_MODE="Disk Persisten Aktif (Data Tersimpan)"
elif grep -q "persistent" /proc/cmdline 2>/dev/null && ! df -T "$HOME" 2>/dev/null | grep -q "tmpfs"; then
  STORAGE_MODE="Partisi Persisten Aktif (Data Tersimpan)"
fi

KERNEL_VER="$(uname -r)"
MEM_INFO="$(free -h | awk '/^Mem:/{print $3 " / " $2}')"
ZRAM_INFO="$(swapon --show=NAME,SIZE --noheadings 2>/dev/null | head -n 1 | xargs || echo 'Siap saat boot')"

printf '\n'
printf '  \033[1;38;5;202m============================================================\033[0m\n'
printf '  \033[1;37m  TI-Lite Ubuntu 24.04 LTS (StarterPackIT Edition)\033[0m\n'
printf '  \033[1;38;5;202m============================================================\033[0m\n'
printf '  \033[1;36mAkun & Role   :\033[0m %s (%s)\n' "${USER:-root}" "$ROLE_NAME"
printf '  \033[1;36mHak Akses     :\033[0m %s\n' "$SUDO_STATE"
printf '  \033[1;36mPenyimpanan   :\033[0m %s\n' "$STORAGE_MODE"
printf '  \033[1;36mKernel Linux  :\033[0m %s\n' "$KERNEL_VER"
printf '  \033[1;36mMemori & ZRAM :\033[0m %s | ZRAM: %s\n' "$MEM_INFO" "${ZRAM_INFO:-Aktif}"
printf '  \033[1;36mToolchain TI  :\033[0m Python %s | GCC %s | VS Code & Packet Tracer\n' \
  "$(python3 --version 2>/dev/null | awk '{print $2}')" \
  "$(gcc -dumpfullversion 2>/dev/null || echo '-')"
printf '  \033[1;38;5;202m============================================================\033[0m\n\n'
TI_INFO_EOF
chmod 755 /usr/local/bin/ti-info

mkdir -p /etc/profile.d
cat << 'SHELL_EOF' > /etc/profile.d/ti-lite-shell.sh
if [ -n "${BASH_VERSION:-}" ] && [[ $- == *i* ]]; then
  alias ll='ls -alF --color=auto'
  alias la='ls -A --color=auto'
  alias cls='clear'
  if [ "$(id -u)" -eq 0 ]; then
    PS1='\[\033[1;31m\][ROOT]\[\033[0m\] \[\033[1;32m\]\u@\h\[\033[0m\]:\[\033[1;34m\]\w\[\033[0m\]\$ '
  elif id -nG 2>/dev/null | grep -qw "sudo"; then
    PS1='\[\033[1;38;5;202m\][ADMIN]\[\033[0m\] \[\033[1;32m\]\u@\h\[\033[0m\]:\[\033[1;34m\]\w\[\033[0m\]\$ '
  elif [ "${USER:-}" = "guest" ]; then
    PS1='\[\033[1;33m\][GUEST]\[\033[0m\] \[\033[0;37m\]\u@\h\[\033[0m\]:\[\033[1;34m\]\w\[\033[0m\]\$ '
  else
    PS1='\[\033[1;36m\][USER]\[\033[0m\] \[\033[1;32m\]\u@\h\[\033[0m\]:\[\033[1;34m\]\w\[\033[0m\]\$ '
  fi
fi
SHELL_EOF
chmod 644 /etc/profile.d/ti-lite-shell.sh

if [ -f /etc/bash.bashrc ] && ! grep -q 'ti-lite-shell.sh' /etc/bash.bashrc; then
  printf '\n[ -r /etc/profile.d/ti-lite-shell.sh ] && . /etc/profile.d/ti-lite-shell.sh\n' >> /etc/bash.bashrc
fi

echo "=== [Chroot 3/6] Instalasi & konfigurasi VS Code, FDM, dan Cisco Packet Tracer ==="
apt-get install -y /tmp/downloads/vscode.deb
rm -f /tmp/downloads/vscode.deb
chmod 4755 /usr/share/code/chrome-sandbox 2>/dev/null || true

cat << 'AA_EOF' > /etc/apparmor.d/code
abi <abi/4.0>,
include <tunables/global>

profile vscode /usr/share/code{/bin,}/code flags=(unconfined) {
  userns,
  include if exists <local/code>
}
AA_EOF

cat << 'CODE_WRAP' > /usr/local/bin/code
#!/bin/bash
if [ "$(id -u)" -eq 0 ]; then
  exec /usr/share/code/bin/code --no-sandbox --user-data-dir="/root/.vscode-root" "$@"
else
  exec /usr/share/code/bin/code "$@"
fi
CODE_WRAP
chmod 755 /usr/local/bin/code

VSCODE_DESKTOP=$(dpkg -L code 2>/dev/null | grep -E '^/usr/share/applications/.*\.desktop$' | grep -vi 'url-handler' | head -n 1 || true)
if [ -z "$VSCODE_DESKTOP" ] || [ ! -f "$VSCODE_DESKTOP" ]; then
  VSCODE_DESKTOP=$(find /usr/share/applications -maxdepth 1 \( -iname '*vscode*.desktop' -o -iname 'code.desktop' \) ! -iname '*url-handler*' | sort | head -n 1 || true)
fi
if [ -z "$VSCODE_DESKTOP" ] || [ ! -f "$VSCODE_DESKTOP" ]; then
  VSCODE_DESKTOP="/usr/share/applications/code.desktop"
  cat << 'VSC_DESK_EOF' > "$VSCODE_DESKTOP"
[Desktop Entry]
Name=Visual Studio Code
Comment=Code Editing. Redefined.
GenericName=Text Editor
Exec=/usr/share/code/code --no-sandbox --password-store=basic %F
Icon=vscode
Type=Application
StartupNotify=true
StartupWMClass=Code
Categories=Utility;TextEditor;Development;IDE;
MimeType=text/plain;inode/directory;
VSC_DESK_EOF
  chmod 644 "$VSCODE_DESKTOP"
else
  sed -i 's|Exec=/usr/share/code/code|Exec=/usr/share/code/code --no-sandbox --password-store=basic|g' "$VSCODE_DESKTOP"
  if ! grep -q '^StartupWMClass=' "$VSCODE_DESKTOP"; then
    sed -i '/^\[Desktop Entry\]/a StartupWMClass=Code' "$VSCODE_DESKTOP"
  fi
fi
VSCODE_DESKTOP_NAME="$(basename "$VSCODE_DESKTOP")"

fix_dns
mkdir -p /etc/skel/.vscode/extensions /etc/skel/.config/Code/User
/usr/share/code/bin/code --no-sandbox --user-data-dir /tmp/vscode-setup \
  --extensions-dir /etc/skel/.vscode/extensions \
  --install-extension formulahendry.code-runner || true
rm -rf /tmp/vscode-setup

cat << 'ARGV_EOF' > /etc/skel/.vscode/argv.json
{
  "password-store": "basic",
  "disable-chromium-sandbox": true,
  "enable-crash-reporter": false
}
ARGV_EOF

cat << 'VSC_SET_EOF' > /etc/skel/.config/Code/User/settings.json
{
  "workbench.colorTheme": "Default Dark Modern",
  "workbench.startupEditor": "none",
  "security.workspace.trust.enabled": false,
  "telemetry.telemetryLevel": "off",
  "update.mode": "none",
  "extensions.ignoreRecommendations": true,
  "files.autoSave": "afterDelay",
  "editor.fontFamily": "'JetBrains Mono', 'DejaVu Sans Mono', monospace",
  "editor.fontLigatures": true,
  "editor.fontSize": 14,
  "editor.minimap.enabled": false,
  "editor.tabSize": 4,
  "editor.renderWhitespace": "selection",
  "editor.bracketPairColorization.enabled": true,
  "terminal.integrated.fontFamily": "'JetBrains Mono', monospace",
  "terminal.integrated.fontSize": 13,
  "code-runner.runInTerminal": true,
  "code-runner.saveFileBeforeRun": true,
  "code-runner.clearPreviousOutput": true
}
VSC_SET_EOF

apt-get install -y /tmp/downloads/fdm.deb
rm -f /tmp/downloads/fdm.deb

FDM_DESKTOP=$(find /usr/share/applications -maxdepth 1 \( -iname '*freedownloadmanager*.desktop' -o -iname '*fdm*.desktop' \) | sort | head -n 1 || true)
if [ -n "$FDM_DESKTOP" ] && [ -f "$FDM_DESKTOP" ]; then
  if ! grep -q '^StartupWMClass=' "$FDM_DESKTOP"; then
    sed -i '/^\[Desktop Entry\]/a StartupWMClass=fdm' "$FDM_DESKTOP"
  fi
fi

mkdir -p /opt/pt /usr/share/desktop-directories /usr/share/applications /usr/share/mime/packages
dpkg-deb -x /tmp/downloads/packettracer.deb /
rm -f /tmp/downloads/packettracer.deb

if [ -f /opt/pt/packettracer.AppImage ] && [ ! -f /opt/pt/bin/PacketTracer ]; then
  chmod +x /opt/pt/packettracer.AppImage
  (cd /opt/pt && ./packettracer.AppImage --appimage-extract >/dev/null 2>&1 || true)
  if [ -x /opt/pt/squashfs-root/AppRun ]; then
    chmod -R a+rX /opt/pt/squashfs-root
    rm -f /opt/pt/packettracer.AppImage
  fi
fi

chmod -R a+rX /opt/pt
chmod +x /opt/pt/bin/PacketTracer /opt/pt/packettracer /opt/pt/squashfs-root/AppRun 2>/dev/null || true

cat << 'PT_WRAP' > /usr/local/bin/packettracer
#!/bin/bash
export PT8HOME=/opt/pt
export QT_AUTO_SCREEN_SCALE_FACTOR=1
export QTWEBENGINE_DISABLE_SANDBOX=1
export QTWEBENGINE_CHROMIUM_FLAGS="--no-sandbox"
if [ -x /opt/pt/bin/PacketTracer ]; then
  export LD_LIBRARY_PATH="/opt/pt/bin${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
  cd /opt/pt/bin || exit 1
  exec ./PacketTracer --no-sandbox "$@" >/dev/null 2>&1
elif [ -x /opt/pt/squashfs-root/AppRun ]; then
  export APPDIR=/opt/pt/squashfs-root
  cd /opt/pt/squashfs-root || exit 1
  exec ./AppRun --no-sandbox "$@" >/dev/null 2>&1
elif [ -x /opt/pt/packettracer.AppImage ]; then
  exec /opt/pt/packettracer.AppImage --appimage-extract-and-run --no-sandbox "$@" >/dev/null 2>&1
else
  echo "Cisco Packet Tracer executable tidak ditemukan di /opt/pt" >&2
  exit 1
fi
PT_WRAP
chmod 755 /usr/local/bin/packettracer

PT_ICON=$(find /opt/pt -iname 'app.png' -o -iname '*packet*tracer*.png' -o -iname 'cisco-pt*.png' 2>/dev/null | head -n 1 || true)
if [ -n "$PT_ICON" ]; then
  mkdir -p /usr/share/pixmaps
  cp "$PT_ICON" /usr/share/pixmaps/cisco-pt.png
  chmod 644 /usr/share/pixmaps/cisco-pt.png
fi
rm -f /usr/share/applications/cisco-pt*.desktop /usr/share/applications/Cisco-PacketTracer*.desktop
cat << 'PT_DESK' > /usr/share/applications/cisco-pt.desktop
[Desktop Entry]
Type=Application
Name=Cisco Packet Tracer
Comment=Simulasi & Visualisasi Jaringan Komputer
Exec=/usr/local/bin/packettracer %f
Icon=cisco-pt
Terminal=false
StartupNotify=true
StartupWMClass=PacketTracer
Categories=Network;Education;Science;
MimeType=application/x-pkt;application/x-pka;application/x-pkz;
PT_DESK
chmod 644 /usr/share/applications/cisco-pt.desktop

echo "=== [Chroot 4/6] Menerapkan tata letak modern dengan identitas & ikon asli Ubuntu ==="
mkdir -p /usr/share/themes /usr/share/icons

if [ -d /tmp/downloads/WhiteSur-gtk-theme ]; then
  (cd /tmp/downloads/WhiteSur-gtk-theme && ./install.sh -d /usr/share/themes -c Dark -c Light -i ubuntu) || echo "Info: menggunakan tema fallback GTK"
  rm -rf /tmp/downloads/WhiteSur-gtk-theme
fi

if [ -d /tmp/downloads/WhiteSur-cursors ]; then
  if [ -d /tmp/downloads/WhiteSur-cursors/dist ]; then
    cp -r /tmp/downloads/WhiteSur-cursors/dist /usr/share/icons/WhiteSur-cursors
  else
    (cd /tmp/downloads/WhiteSur-cursors && ./install.sh) || true
    if [ -d /root/.local/share/icons/WhiteSur-cursors ]; then
      mv /root/.local/share/icons/WhiteSur-cursors /usr/share/icons/
    fi
  fi
  rm -rf /tmp/downloads/WhiteSur-cursors
fi

chmod -R a+rX /usr/share/themes /usr/share/icons 2>/dev/null || true

if [ -d /usr/share/themes/WhiteSur-Dark ]; then
  GTK_THEME_NAME="WhiteSur-Dark"
else
  GTK_THEME_NAME="Greybird-dark"
fi

if [ -d /usr/share/icons/Papirus-Dark ]; then
  ICON_THEME_NAME="Papirus-Dark"
else
  ICON_THEME_NAME="elementary-xfce-dark"
fi

if [ -d /usr/share/icons/WhiteSur-cursors ]; then
  CURSOR_THEME_NAME="WhiteSur-cursors"
else
  CURSOR_THEME_NAME="default"
fi

mkdir -p /usr/share/plank/themes/Modern-Dock
cat << 'PLANK_THEME_EOF' > /usr/share/plank/themes/Modern-Dock/dock.theme
[PlankTheme]
TopRoundness=16
BottomRoundness=16
LineWidth=1
OuterStrokeColor=255;;255;;255;;52
FillStartColor=24;;28;;44;;195
FillEndColor=16;;19;;32;;215
InnerStrokeColor=255;;255;;255;;25

[PlankDockTheme]
HorizPadding=7
TopPadding=2.5
BottomPadding=2.5
ItemPadding=4.5
IndicatorSize=5
IconShadowSize=1
UrgentBounceHeight=1.66
LaunchBounceHeight=0.625
FadeOpacity=1
ClickTime=300
UrgentHueShift=150
CascadeHide=true
BadgeColor=235;;64;;52;;255
PLANK_THEME_EOF

mkdir -p /etc/skel/.config/plank/dock1/launchers
DOCK_LIST=()
idx=1
add_dock_app() {
  local pattern="$1"
  local desktop_file
  desktop_file=$(find /usr/share/applications -maxdepth 1 -iname "$pattern" | sort | head -n 1 || true)
  if [ -n "$desktop_file" ] && [ -f "$desktop_file" ]; then
    local item_name
    item_name=$(printf "%02d-%s.dockitem" "$idx" "$(basename "$desktop_file" .desktop)")
    cat << DOCK_EOF > "/etc/skel/.config/plank/dock1/launchers/$item_name"
[PlankDockItemPreferences]
Launcher=file://$desktop_file
DOCK_EOF
    DOCK_LIST+=("'$item_name'")
    idx=$((idx + 1))
  fi
}

add_dock_app "thunar.desktop"
add_dock_app "firefox*.desktop"
add_dock_app "$VSCODE_DESKTOP_NAME"
add_dock_app "cisco-pt.desktop"
add_dock_app "*wireshark*.desktop"
add_dock_app "xfce4-terminal*.desktop"
add_dock_app "libreoffice-writer.desktop"
add_dock_app "*freedownloadmanager*.desktop"

DOCK_ITEMS_STR="[$(IFS=,; echo "${DOCK_LIST[*]}")]"

mkdir -p /etc/dconf/profile /etc/dconf/db/local.d
cat << 'DCONF_PROF_EOF' > /etc/dconf/profile/user
user-db:user
system-db:local
DCONF_PROF_EOF

cat << DCONF_LOCAL_EOF > /etc/dconf/db/local.d/01-ti-lite
[org/gnome/desktop/interface]
color-scheme='prefer-dark'
gtk-theme='${GTK_THEME_NAME}'
icon-theme='${ICON_THEME_NAME}'
cursor-theme='${CURSOR_THEME_NAME}'
font-name='Inter 10'

[net/launchpad/plank/docks/dock1]
theme='Modern-Dock'
position='bottom'
alignment='center'
icon-size=48
zoom-enabled=true
zoom-percent=145
hide-mode='intellihide'
show-dock-item=false
dock-items=${DOCK_ITEMS_STR}
DCONF_LOCAL_EOF

dconf update

mkdir -p /etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml
mkdir -p /etc/skel/.config/xfce4/panel/launcher-8
mkdir -p /etc/skel/.config/gtk-3.0
mkdir -p /etc/skel/.config/xfce4/terminal

cat << 'USERDIRS_EOF' > /etc/skel/.config/user-dirs.dirs
XDG_DESKTOP_DIR="$HOME/Desktop"
XDG_DOWNLOAD_DIR="$HOME/Downloads"
XDG_TEMPLATES_DIR="$HOME/Templates"
XDG_PUBLICSHARE_DIR="$HOME/Public"
XDG_DOCUMENTS_DIR="$HOME/Documents"
XDG_MUSIC_DIR="$HOME/Music"
XDG_PICTURES_DIR="$HOME/Pictures"
XDG_VIDEOS_DIR="$HOME/Videos"
USERDIRS_EOF
echo "en_US" > /etc/skel/.config/user-dirs.locale

cat << 'SPOT_EOF' > /etc/skel/.config/xfce4/panel/launcher-8/spotlight.desktop
[Desktop Entry]
Type=Application
Name=App Search
Comment=Cari dan buka aplikasi dengan cepat
Exec=xfce4-appfinder --collapsed
Icon=system-search-symbolic
Terminal=false
SPOT_EOF
chmod +x /etc/skel/.config/xfce4/panel/launcher-8/spotlight.desktop

cat << 'PANEL_EOF' > /etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-panel.xml
<?xml version="1.0" encoding="UTF-8"?>
<channel name="xfce4-panel" version="1.0">
  <property name="configver" type="int" value="2"/>
  <property name="panels" type="array">
    <value type="int" value="1"/>
    <property name="panel-1" type="empty">
      <property name="position" type="string" value="p=6;x=0;y=0"/>
      <property name="length" type="uint" value="100"/>
      <property name="position-locked" type="bool" value="true"/>
      <property name="size" type="uint" value="28"/>
      <property name="icon-size" type="uint" value="16"/>
      <property name="dark-mode" type="bool" value="true"/>
      <property name="plugin-ids" type="array">
        <value type="int" value="1"/>
        <value type="int" value="2"/>
        <value type="int" value="3"/>
        <value type="int" value="4"/>
        <value type="int" value="5"/>
        <value type="int" value="8"/>
        <value type="int" value="6"/>
        <value type="int" value="7"/>
      </property>
    </property>
  </property>
  <property name="plugins" type="empty">
    <property name="plugin-1" type="string" value="whiskermenu"/>
    <property name="plugin-2" type="string" value="tasklist">
      <property name="flat-buttons" type="bool" value="true"/>
      <property name="show-handle" type="bool" value="false"/>
      <property name="show-labels" type="bool" value="true"/>
      <property name="grouping" type="uint" value="1"/>
    </property>
    <property name="plugin-3" type="string" value="separator">
      <property name="expand" type="bool" value="true"/>
      <property name="style" type="uint" value="0"/>
    </property>
    <property name="plugin-4" type="string" value="systray">
      <property name="icon-size" type="int" value="16"/>
      <property name="square-icons" type="bool" value="true"/>
    </property>
    <property name="plugin-5" type="string" value="pulseaudio">
      <property name="enable-keyboard-shortcuts" type="bool" value="true"/>
    </property>
    <property name="plugin-8" type="string" value="launcher">
      <property name="items" type="array">
        <value type="string" value="spotlight.desktop"/>
      </property>
    </property>
    <property name="plugin-6" type="string" value="clock">
      <property name="digital-layout" type="uint" value="3"/>
      <property name="digital-time-format" type="string" value="%a %d %b   %H:%M"/>
    </property>
    <property name="plugin-7" type="string" value="actions"/>
  </property>
</channel>
PANEL_EOF

cat << WHISKER_EOF > /etc/skel/.config/xfce4/panel/whiskermenu-1.rc
favorites=${VSCODE_DESKTOP_NAME},cisco-pt.desktop,firefox.desktop,xfce4-terminal.desktop,thunar.desktop,libreoffice-writer.desktop
button-title=  Ubuntu
button-icon=distributor-logo-ubuntu
show-button-title=true
show-button-icon=true
launcher-show-name=true
launcher-show-description=false
launcher-show-tooltip=true
view-mode=1
position-search-alternate=true
position-commands-alternate=true
position-categories-alternate=true
menu-width=620
menu-height=500
menu-opacity=95
WHISKER_EOF

cat << XFWM_EOF > /etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml/xfwm4.xml
<?xml version="1.0" encoding="UTF-8"?>
<channel name="xfwm4" version="1.0">
  <property name="general" type="empty">
    <property name="theme" type="string" value="${GTK_THEME_NAME}"/>
    <property name="button_layout" type="string" value="CHM|"/>
    <property name="title_alignment" type="string" value="center"/>
    <property name="title_font" type="string" value="Inter Semi-Bold 10"/>
    <property name="use_compositing" type="bool" value="true"/>
    <property name="show_dock_shadow" type="bool" value="false"/>
    <property name="show_frame_shadow" type="bool" value="true"/>
    <property name="show_popup_shadow" type="bool" value="true"/>
    <property name="frame_opacity" type="int" value="100"/>
  </property>
</channel>
XFWM_EOF

cat << XSET_EOF > /etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml/xsettings.xml
<?xml version="1.0" encoding="UTF-8"?>
<channel name="xsettings" version="1.0">
  <property name="Net" type="empty">
    <property name="ThemeName" type="string" value="${GTK_THEME_NAME}"/>
    <property name="IconThemeName" type="string" value="${ICON_THEME_NAME}"/>
    <property name="EnableEventSounds" type="bool" value="false"/>
  </property>
  <property name="Gtk" type="empty">
    <property name="CursorThemeName" type="string" value="${CURSOR_THEME_NAME}"/>
    <property name="CursorThemeSize" type="int" value="24"/>
    <property name="FontName" type="string" value="Inter 10"/>
    <property name="MonospaceFontName" type="string" value="JetBrains Mono 10"/>
    <property name="DecorationLayout" type="string" value="close,minimize,maximize:"/>
  </property>
  <property name="Xft" type="empty">
    <property name="Antialias" type="int" value="1"/>
    <property name="Hinting" type="int" value="1"/>
    <property name="HintStyle" type="string" value="hintslight"/>
    <property name="RGBA" type="string" value="rgb"/>
  </property>
</channel>
XSET_EOF

cat << 'XFDESK_EOF' > /etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-desktop.xml
<?xml version="1.0" encoding="UTF-8"?>
<channel name="xfce4-desktop" version="1.0">
  <property name="desktop-icons" type="empty">
    <property name="style" type="int" value="2"/>
    <property name="icon-size" type="uint" value="48"/>
    <property name="file-icons" type="empty">
      <property name="show-home" type="bool" value="false"/>
      <property name="show-filesystem" type="bool" value="false"/>
      <property name="show-trash" type="bool" value="false"/>
      <property name="show-removable" type="bool" value="false"/>
    </property>
  </property>
</channel>
XFDESK_EOF

cat << 'CSS_EOF' > /etc/skel/.config/gtk-3.0/gtk.css
.xfce4-panel {
  background-color: rgba(16, 20, 34, 0.82);
  border-bottom: 1px solid rgba(255, 255, 255, 0.10);
  color: #f4f6fb;
  font-weight: 500;
}
.xfce4-panel button {
  border-radius: 6px;
  margin: 2px 1px;
  padding: 0 6px;
}
.xfce4-panel button:hover {
  background-color: rgba(255, 255, 255, 0.14);
}
#whiskermenu-window {
  background-color: rgba(20, 24, 40, 0.95);
  border-radius: 14px;
  border: 1px solid rgba(255, 255, 255, 0.14);
}
CSS_EOF

cat << 'TERM_EOF' > /etc/skel/.config/xfce4/terminal/terminalrc
[Configuration]
FontName=JetBrains Mono 11
MiscAlwaysShowTabs=FALSE
MiscBell=FALSE
MiscBordersDefault=TRUE
MiscCursorBlinks=TRUE
MiscCursorShape=TERMINAL_CURSOR_SHAPE_IBEAM
MiscMenubarDefault=FALSE
MiscShowUnsafePasteDialog=FALSE
ScrollingBar=SCROLLBAR_NONE
BackgroundMode=TERMINAL_BACKGROUND_TRANSPARENT
BackgroundDarkness=0.900000
ColorForeground=#cdd6f4
ColorBackground=#141726
ColorCursor=#f5e0dc
ColorPalette=#45475a;#f38ba8;#a6e3a1;#f9e2af;#89b4fa;#f5c2e7;#94e2d5;#bac2de;#585b70;#f38ba8;#a6e3a1;#f9e2af;#89b4fa;#f5c2e7;#94e2d5;#a6adc8
TERM_EOF

cat << INIT_EOF > /usr/local/bin/ti-lite-session-init.sh
#!/bin/bash
for i in \$(seq 1 20); do
  pgrep -x xfdesktop >/dev/null && break
  sleep 0.5
done
sleep 1

xdg-user-dirs-update 2>/dev/null || true

if [ -d "\$HOME/Latihan-Coding" ]; then
  mkdir -p "\$HOME/.config/gtk-3.0"
  BOOKMARK_URI="file://\$HOME/Latihan-Coding Latihan-Coding"
  if ! grep -qF "file://\$HOME/Latihan-Coding" "\$HOME/.config/gtk-3.0/bookmarks" 2>/dev/null; then
    printf '%s\n' "\$BOOKMARK_URI" >> "\$HOME/.config/gtk-3.0/bookmarks"
  fi
fi

gsettings set org.gnome.desktop.interface color-scheme 'prefer-dark' 2>/dev/null || true
gsettings set org.gnome.desktop.interface gtk-theme '${GTK_THEME_NAME}' 2>/dev/null || true
gsettings set org.gnome.desktop.interface icon-theme '${ICON_THEME_NAME}' 2>/dev/null || true
gsettings set org.gnome.desktop.interface cursor-theme '${CURSOR_THEME_NAME}' 2>/dev/null || true
gsettings set org.gnome.desktop.interface font-name 'Inter 10' 2>/dev/null || true

PLANK_PATH="net.launchpad.plank.dock.settings:/net/launchpad/plank/docks/dock1/"
gsettings set "\$PLANK_PATH" theme 'Modern-Dock' 2>/dev/null || true
gsettings set "\$PLANK_PATH" position 'bottom' 2>/dev/null || true
gsettings set "\$PLANK_PATH" alignment 'center' 2>/dev/null || true
gsettings set "\$PLANK_PATH" icon-size 48 2>/dev/null || true
gsettings set "\$PLANK_PATH" zoom-enabled true 2>/dev/null || true
gsettings set "\$PLANK_PATH" zoom-percent 145 2>/dev/null || true
gsettings set "\$PLANK_PATH" hide-mode 'intellihide' 2>/dev/null || true
gsettings set "\$PLANK_PATH" show-dock-item false 2>/dev/null || true

if [ ! -f "\$HOME/.config/plank/dock1/.ti_dock_initialized" ]; then
  gsettings set "\$PLANK_PATH" dock-items "${DOCK_ITEMS_STR}" 2>/dev/null || true
  dconf write /net/launchpad/plank/docks/dock1/dock-items "${DOCK_ITEMS_STR}" 2>/dev/null || true
  mkdir -p "\$HOME/.config/plank/dock1"
  touch "\$HOME/.config/plank/dock1/.ti_dock_initialized"
fi

if [ ! -f "\$HOME/.config/xfce4/.ti_shortcuts_ready" ]; then
  xfconf-query -c xfce4-keyboard-shortcuts -p "/commands/custom/<Primary><Alt>t" -n -t string -s "xfce4-terminal" 2>/dev/null || true
  xfconf-query -c xfce4-keyboard-shortcuts -p "/commands/custom/<Alt>space" -n -t string -s "xfce4-appfinder --collapsed" 2>/dev/null || true
  xfconf-query -c xfce4-keyboard-shortcuts -p "/commands/custom/<Super>e" -n -t string -s "thunar" 2>/dev/null || true
  xfconf-query -c xfce4-keyboard-shortcuts -p "/commands/custom/Print" -n -t string -s "xfce4-screenshooter" 2>/dev/null || true
  mkdir -p "\$HOME/.config/xfce4"
  touch "\$HOME/.config/xfce4/.ti_shortcuts_ready"
fi

for f in "\$HOME"/Desktop/*.desktop; do
  if [ -f "\$f" ]; then
    chmod +x "\$f"
    gio set "\$f" metadata::trusted true 2>/dev/null || true
  fi
done

WALLPAPER="/usr/share/backgrounds/ti-lite-wallpaper.jpg"
if [ -f "\$WALLPAPER" ]; then
  for prop in \$(xfconf-query -c xfce4-desktop -l 2>/dev/null | grep "last-image"); do
    xfconf-query -c xfce4-desktop -p "\$prop" -s "\$WALLPAPER" 2>/dev/null || true
  done
  for mon in \$(xrandr --query 2>/dev/null | awk '/ connected/{print \$1}'); do
    xfconf-query -c xfce4-desktop -p "/backdrop/screen0/monitor\${mon}/workspace0/last-image" -n -t string -s "\$WALLPAPER" 2>/dev/null || true
    xfconf-query -c xfce4-desktop -p "/backdrop/screen0/monitor\${mon}/workspace0/image-style" -n -t int -s 5 2>/dev/null || true
  done
fi

if ! pgrep -u "\$USER" -x plank >/dev/null 2>&1; then
  nohup plank >/dev/null 2>&1 &
fi
INIT_EOF
chmod 755 /usr/local/bin/ti-lite-session-init.sh

mkdir -p /etc/skel/.config/autostart
cat << 'AUTO_EOF' > /etc/skel/.config/autostart/ti-lite-session-init.desktop
[Desktop Entry]
Type=Application
Name=TI-Lite Desktop Session Setup
Exec=/usr/local/bin/ti-lite-session-init.sh
X-GNOME-Autostart-enabled=true
NoDisplay=true
AUTO_EOF

mkdir -p /etc/skel/Desktop /etc/skel/Downloads /etc/skel/Documents \
  /etc/skel/Pictures /etc/skel/Music /etc/skel/Videos \
  /etc/skel/Templates /etc/skel/Public /etc/skel/Latihan-Coding

[ -f "$VSCODE_DESKTOP" ] && cp "$VSCODE_DESKTOP" "/etc/skel/Desktop/$VSCODE_DESKTOP_NAME"
[ -f /usr/share/applications/cisco-pt.desktop ] && cp /usr/share/applications/cisco-pt.desktop /etc/skel/Desktop/cisco-pt.desktop
chmod +x /etc/skel/Desktop/*.desktop 2>/dev/null || true

cat << 'PY_EOF' > /etc/skel/Latihan-Coding/hello.py
print("Halo dari Python 3 di TI-Lite Ubuntu 24.04 LTS!")
PY_EOF

cat << 'C_EOF' > /etc/skel/Latihan-Coding/hello.c
#include <stdio.h>

int main(void) {
    printf("Halo dari bahasa C di TI-Lite Ubuntu 24.04 LTS!\n");
    return 0;
}
C_EOF

cat << 'CPP_EOF' > /etc/skel/Latihan-Coding/hello.cpp
#include <iostream>

int main() {
    std::cout << "Halo dari C++ di TI-Lite Ubuntu 24.04 LTS!" << std::endl;
    return 0;
}
CPP_EOF

cat << 'JAVA_EOF' > /etc/skel/Latihan-Coding/Hello.java
public class Hello {
    public static void main(String[] args) {
        System.out.println("Halo dari Java di TI-Lite Ubuntu 24.04 LTS!");
    }
}
JAVA_EOF

cat << 'DOC_EOF' > /etc/skel/Desktop/BACA_DULU.txt
===================================================================
          Selamat Datang di TI-Lite Ubuntu 24.04 LTS
===================================================================

1. DAFTAR AKUN & PENYIMPANAN SELEKTIF:
   - admin : Password "admin" -> Administrator penuh (data TERSIMPAN saat restart)
   - user  : Password "user"  -> Praktikan standar, tanpa sudo (data TERSIMPAN saat restart)
   - guest : Tanpa password   -> Tamu terbatas di RAM (data OTOMATIS HILANG saat restart)

2. PINTASAN CEPAT & INFORMASI SISTEM:
   - Buka Terminal       : Ctrl + Alt + T (ketik "ti-info" untuk cek status role & OS)
   - Cari Aplikasi Cepat : Alt + Space
   - Buka File Manager   : Super + E (folder Latihan-Coding ada di sidebar kiri)
   - Tangkap Layar       : Tombol PrintScreen

3. VISUAL STUDIO CODE & CISCO PACKET TRACER:
   - VS Code dan Packet Tracer tersedia langsung di Dock bawah serta Desktop.
   - Di VS Code, buka folder "Latihan-Coding" lalu klik tombol ▶ (Run Code) di kanan atas.

4. TIPS DATABASE & SESI AKUN:
   - Menyalakan MariaDB (khusus akun admin): sudo systemctl start mariadb
   - Mematikan MariaDB  (khusus akun admin): sudo systemctl stop mariadb
   - Pindah akun (Switch User / Log Out)   : Klik menu di pojok kanan atas layar.
DOC_EOF

chmod -R a+rX /etc/skel

echo "=== [Chroot 5/6] Membuat akun manual, avatar role, Polkit & penyimpanan selektif ==="
for grp in sudo adm dialout cdrom plugdev audio video netdev wireshark nopasswdlogin; do
  groupadd -f "$grp"
done

id -u admin >/dev/null 2>&1 || useradd -m -k /etc/skel -s /bin/bash -c "Administrator" admin
echo "admin:admin" | chpasswd
usermod -aG sudo,adm,dialout,cdrom,plugdev,audio,video,netdev,wireshark admin

id -u user >/dev/null 2>&1 || useradd -m -k /etc/skel -s /bin/bash -c "Standard User" user
echo "user:user" | chpasswd
usermod -aG plugdev,audio,video,netdev,wireshark user

id -u guest >/dev/null 2>&1 || useradd -m -k /etc/skel -s /bin/bash -c "Guest Session" guest
passwd -d guest
usermod -aG nopasswdlogin,audio,video guest

mkdir -p /var/lib/AccountsService/icons /var/lib/AccountsService/users
python3 - << 'AVATAR_PY_EOF'
import math
import struct
import zlib

def render_avatar(out_path, top_rgb, bot_rgb):
    w = h = 128
    rows = []
    for y in range(h):
        row = bytearray([0])
        t = y / (h - 1)
        br = int(top_rgb[0] * (1.0 - t) + bot_rgb[0] * t)
        bg = int(top_rgb[1] * (1.0 - t) + bot_rgb[1] * t)
        bb = int(top_rgb[2] * (1.0 - t) + bot_rgb[2] * t)
        for x in range(w):
            dist = math.hypot(x - 63.5, y - 63.5)
            if dist > 62.0:
                row.extend((0, 0, 0, 0))
            else:
                alpha = 255 if dist < 60.5 else int(255 * (62.0 - dist) / 1.5)
                head = math.hypot(x - 63.5, y - 45.0) < 17.0
                shoulders = (y > 68.0) and (math.hypot((x - 63.5) * 0.78, y - 104.0) < 33.0)
                if head or shoulders:
                    row.extend((248, 250, 252, alpha))
                else:
                    row.extend((br, bg, bb, alpha))
        rows.append(bytes(row))
    raw = b"".join(rows)
    def chunk(tag, data):
        crc = zlib.crc32(tag + data) & 0xFFFFFFFF
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", crc)
    ihdr = struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")
    with open(out_path, "wb") as fh:
        fh.write(png)

render_avatar("/var/lib/AccountsService/icons/admin", (233, 84, 32), (185, 43, 39))
render_avatar("/var/lib/AccountsService/icons/user", (37, 99, 235), (14, 165, 233))
render_avatar("/var/lib/AccountsService/icons/guest", (71, 85, 105), (13, 148, 136))
AVATAR_PY_EOF
chmod 644 /var/lib/AccountsService/icons/*

for acct in admin user guest; do
  cp "/var/lib/AccountsService/icons/$acct" "/home/$acct/.face"
  chmod 644 "/home/$acct/.face"
  cat << ACCT_EOF > "/var/lib/AccountsService/users/$acct"
[User]
Session=xfce
XSession=xfce
Icon=/var/lib/AccountsService/icons/$acct
SystemAccount=false
ACCT_EOF
  chmod 644 "/var/lib/AccountsService/users/$acct"
done

chmod 700 /home/admin /home/user /home/guest
chown -R admin:admin /home/admin
chown -R user:user /home/user
chown -R guest:guest /home/guest

mkdir -p /etc/polkit-1/rules.d
cat << 'POLKIT_EOF' > /etc/polkit-1/rules.d/50-ti-lite-roles.rules
polkit.addAdminRule(function(action, subject) {
    return ["unix-group:sudo"];
});

polkit.addRule(function(action, subject) {
    if (subject.user === "guest") {
        if (action.id.indexOf("org.freedesktop.udisks2.") === 0 ||
            action.id === "org.freedesktop.NetworkManager.settings.modify.system" ||
            action.id.indexOf("org.freedesktop.systemd1.") === 0 ||
            action.id.indexOf("org.freedesktop.packagekit.") === 0) {
            return polkit.Result.NO;
        }
    }
});

polkit.addRule(function(action, subject) {
    if (subject.isInGroup("netdev") &&
        (action.id === "org.freedesktop.NetworkManager.network-control" ||
         action.id === "org.freedesktop.NetworkManager.enable-disable-wifi" ||
         action.id === "org.freedesktop.NetworkManager.settings.modify.own" ||
         action.id === "org.freedesktop.NetworkManager.wifi.scan")) {
        return polkit.Result.YES;
    }
});
POLKIT_EOF

mkdir -p /usr/local/sbin
cat << 'GUEST_RST' > /usr/local/sbin/ti-lite-guest-reset.sh
#!/bin/bash
if [ "$USER" = "guest" ] && [ -d /home/guest ]; then
  find /home/guest -mindepth 1 -maxdepth 1 -exec rm -rf {} + 2>/dev/null || true
  cp -a /etc/skel/. /home/guest/ 2>/dev/null || true
  [ -f /var/lib/AccountsService/icons/guest ] && cp /var/lib/AccountsService/icons/guest /home/guest/.face 2>/dev/null || true
  chown -R guest:guest /home/guest 2>/dev/null || true
  chmod 700 /home/guest 2>/dev/null || true
fi
exit 0
GUEST_RST
chmod 755 /usr/local/sbin/ti-lite-guest-reset.sh

if [ -f /etc/pam.d/lightdm ] && ! grep -q "nopasswdlogin" /etc/pam.d/lightdm; then
  sed -i '/@include common-auth/i auth sufficient pam_succeed_if.so user ingroup nopasswdlogin' /etc/pam.d/lightdm
fi

(grep -rl "user-session=ubuntu" /usr/share/lightdm/ /etc/lightdm/ 2>/dev/null || true) | xargs -r rm -f
(grep -rl "autologin-user" /usr/share/lightdm/ /etc/lightdm/ 2>/dev/null || true) | xargs -r sed -i '/autologin-user/d'

mkdir -p /etc/lightdm/lightdm.conf.d
cat << 'LCONF_EOF' > /etc/lightdm/lightdm.conf.d/zz-xfce.conf
[Seat:*]
user-session=xfce
greeter-session=lightdm-gtk-greeter
greeter-hide-users=false
greeter-show-manual-login=true
allow-guest=false
session-setup-script=/usr/local/sbin/ti-lite-guest-reset.sh
session-cleanup-script=/usr/local/sbin/ti-lite-guest-reset.sh
LCONF_EOF

mkdir -p /etc/lightdm/lightdm-gtk-greeter.conf.d
cat << LDM_EOF > /etc/lightdm/lightdm-gtk-greeter.conf.d/99-ti-lite.conf
[greeter]
theme-name=${GTK_THEME_NAME}
icon-theme-name=${ICON_THEME_NAME}
cursor-theme-name=${CURSOR_THEME_NAME}
font-name=Inter 10
background=/usr/share/backgrounds/ti-lite-wallpaper.jpg
hide-user-image=false
indicators=~host;~spacer;~clock;~spacer;~session;~a11y;~power
clock-format=%a, %d %b  %H:%M
position=50%,center 50%,center
LDM_EOF

cat << 'CASPER_CONF_EOF' > /etc/casper.conf
export USERNAME="user"
export USERFULLNAME="Standard User"
export HOST="ti-lite-ubuntu"
export BUILD_SYSTEM="Ubuntu"
export FLAVOUR="TI-Lite"
CASPER_CONF_EOF

for hook in 15autologin 25adduser; do
  if [ -f "/usr/share/initramfs-tools/scripts/casper-bottom/$hook" ]; then
    cat << 'NOOP_EOF' > "/usr/share/initramfs-tools/scripts/casper-bottom/$hook"
#!/bin/sh
PREREQ=""
if [ "$1" = "prereqs" ]; then
  echo "$PREREQ"
  exit 0
fi
exit 0
NOOP_EOF
    chmod 755 "/usr/share/initramfs-tools/scripts/casper-bottom/$hook"
  fi
done

cat << 'GUARD_SH' > /usr/local/sbin/ti-lite-login-guard.sh
#!/bin/bash
rm -f /etc/sudoers.d/casper
for f in /etc/lightdm/lightdm.conf /etc/lightdm/lightdm.conf.d/*.conf; do
  [ -f "$f" ] && sed -i '/^autologin-user/d' "$f"
done

if id -u guest >/dev/null 2>&1; then
  GUEST_UID=$(id -u guest)
  GUEST_GID=$(id -g guest)
  mkdir -p /home/guest
  if ! mountpoint -q /home/guest; then
    mount -t tmpfs -o "mode=0700,nosuid,nodev,size=512M,uid=${GUEST_UID},gid=${GUEST_GID}" tmpfs /home/guest 2>/dev/null || true
  fi
  find /home/guest -mindepth 1 -maxdepth 1 -exec rm -rf {} + 2>/dev/null || true
  cp -a /etc/skel/. /home/guest/ 2>/dev/null || true
  [ -f /var/lib/AccountsService/icons/guest ] && cp /var/lib/AccountsService/icons/guest /home/guest/.face 2>/dev/null || true
  chown -R guest:guest /home/guest 2>/dev/null || true
  chmod 700 /home/guest 2>/dev/null || true
fi

PERSIST_DEV=$(blkid -L TI_PERSIST 2>/dev/null || true)

if [ -z "$PERSIST_DEV" ] && systemd-detect-virt --vm >/dev/null 2>&1; then
  for dev_name in $(lsblk -dn -o NAME,TYPE 2>/dev/null | awk '$2=="disk"{print $1}'); do
    case "$dev_name" in
      loop*|ram*|zram*|sr*|fd*|mtd*) continue ;;
    esac
    dev_path="/dev/$dev_name"
    [ -b "$dev_path" ] || continue
    [ "$(cat "/sys/block/$dev_name/ro" 2>/dev/null || echo 1)" = "0" ] || continue
    [ "$(cat "/sys/block/$dev_name/removable" 2>/dev/null || echo 1)" = "0" ] || continue
    part_count=$(lsblk -n "$dev_path" 2>/dev/null | wc -l)
    [ "$part_count" -eq 1 ] || continue
    if [ -z "$(blkid -p "$dev_path" 2>/dev/null)" ]; then
      disk_bytes=$(lsblk -dbn -o SIZE "$dev_path" 2>/dev/null || echo 0)
      if [ "${disk_bytes:-0}" -ge 1073741824 ]; then
        if mkfs.ext4 -F -q -L TI_PERSIST "$dev_path" >/dev/null 2>&1; then
          PERSIST_DEV="$dev_path"
          break
        fi
      fi
    fi
  done
fi

if [ -n "$PERSIST_DEV" ] && [ -b "$PERSIST_DEV" ]; then
  mkdir -p /mnt/ti-persist
  if mountpoint -q /mnt/ti-persist || mount -t ext4 -o noatime "$PERSIST_DEV" /mnt/ti-persist 2>/dev/null; then
    for u in admin user; do
      if id -u "$u" >/dev/null 2>&1; then
        mkdir -p "/mnt/ti-persist/home/$u"
        if [ ! -f "/mnt/ti-persist/home/$u/.ti_home_ready" ]; then
          cp -a /etc/skel/. "/mnt/ti-persist/home/$u/"
          [ -f "/var/lib/AccountsService/icons/$u" ] && cp "/var/lib/AccountsService/icons/$u" "/mnt/ti-persist/home/$u/.face" 2>/dev/null || true
          touch "/mnt/ti-persist/home/$u/.ti_home_ready"
          chown -R "$u:$u" "/mnt/ti-persist/home/$u"
          chmod 700 "/mnt/ti-persist/home/$u"
        fi
        if ! mountpoint -q "/home/$u"; then
          mount --bind "/mnt/ti-persist/home/$u" "/home/$u"
        fi
        chown "$u:$u" "/home/$u"
        chmod 700 "/home/$u"
      fi
    done
  fi
fi

chmod 700 /home/admin /home/user /home/guest 2>/dev/null || true
exit 0
GUARD_SH
chmod 755 /usr/local/sbin/ti-lite-login-guard.sh

cat << 'GUARD_SVC' > /etc/systemd/system/ti-lite-login-guard.service
[Unit]
Description=TI-Lite Manual Login, Guest Reset & Admin/User Persistence
Before=lightdm.service display-manager.service
After=local-fs.target systemd-udevd.service

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/ti-lite-login-guard.sh
ExecStop=/bin/sync
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
GUARD_SVC

echo "=== [Chroot 6/6] Layanan sistem, pembersihan, quality gate & initramfs ==="
systemctl disable mariadb || true
systemctl enable NetworkManager systemd-resolved lightdm zramswap ti-lite-login-guard.service 2>/dev/null || true

mkdir -p /etc/netplan
cat << 'NET_EOF' > /etc/netplan/01-network-manager-all.yaml
network:
  version: 2
  renderer: NetworkManager
NET_EOF

mkdir -p /etc/default
cat << 'ZRAM_EOF' > /etc/default/zramswap
ALGO=lz4
PERCENT=50
ZRAM_EOF

apt-get autoremove -y
apt-get clean
rm -f /usr/sbin/policy-rc.d
ln -sf /run/systemd/resolve/stub-resolv.conf /etc/resolv.conf

echo "=== Menjalankan Quality Gate (18 Pemeriksaan Sistem) ==="
test -f /usr/share/xsessions/xfce.desktop || die_chroot "Sesi xfce.desktop tidak ditemukan."
test -d /usr/share/icons/Papirus-Dark || die_chroot "Tema ikon Papirus-Dark tidak ditemukan."
if [ -d /usr/share/icons/WhiteSur ] || [ -d /usr/share/icons/WhiteSur-dark ]; then
  die_chroot "Tema ikon Apple WhiteSur terdeteksi padahal dilarang."
fi
test -f /etc/dconf/db/local || die_chroot "Database dconf Plank belum terkompilasi."
grep -ril "$VSCODE_DESKTOP_NAME" /etc/skel/.config/plank/dock1/launchers/ >/dev/null || \
  die_chroot "Shortcut VS Code belum masuk ke Plank Dock bawah."
test -x /usr/local/bin/ti-info || die_chroot "Utilitas ti-info tidak ditemukan."
test -f /var/lib/AccountsService/icons/admin && test -f /var/lib/AccountsService/icons/user && test -f /var/lib/AccountsService/icons/guest || \
  die_chroot "Avatar akun LightDM belum lengkap."

lightdm --show-config 2>&1
lightdm --show-config 2>&1 | grep -q "user-session=xfce" || die_chroot "user-session bukan xfce."
lightdm --show-config 2>&1 | grep -q "greeter-session=lightdm-gtk-greeter" || die_chroot "greeter-session salah."
if lightdm --show-config 2>&1 | grep -q "autologin-user="; then
  die_chroot "autologin-user masih aktif."
fi

id admin && id user && id guest
id -nG admin | grep -qw "sudo" || die_chroot "admin belum masuk grup sudo."
if id -nG user | grep -qw "sudo"; then
  die_chroot "user tidak boleh memiliki akses sudo."
fi
if id -nG guest | grep -qw "sudo"; then
  die_chroot "guest tidak boleh memiliki akses sudo."
fi
id -nG guest | grep -qw "nopasswdlogin" || die_chroot "guest belum masuk grup nopasswdlogin."

for cmd in xfce4-session plank firefox code packettracer gcc g++ python3 java git mariadb sqlite3 wireshark nmap libreoffice mkfs.ext4 xdg-user-dirs-update lsb_release; do
  command -v "$cmd" >/dev/null || die_chroot "Komponen wajib '$cmd' tidak ditemukan."
done
test -x /opt/pt/bin/PacketTracer || test -x /opt/pt/squashfs-root/AppRun || test -x /opt/pt/packettracer.AppImage || {
  ls -la /opt/pt 2>/dev/null || true
  die_chroot "Binary Cisco Packet Tracer di /opt/pt tidak ditemukan."
}
test -x /opt/freedownloadmanager/fdm || dpkg -s freedownloadmanager >/dev/null 2>&1 || \
  die_chroot "Free Download Manager tidak ditemukan."
echo "=== Seluruh 18 pemeriksaan Quality Gate BERHASIL ==="

update-initramfs -u -k all
rm -rf /tmp/* /var/lib/apt/lists/*
CHROOT_EOF

cleanup
trap - EXIT

log_phase "[5/9] Menyalin kernel, initrd & manifest paket ke struktur ISO"
cp "$(ls -1 "$CHROOT"/boot/vmlinuz-* | sort -V | tail -n 1)" "$IMAGE/casper/vmlinuz"
cp "$(ls -1 "$CHROOT"/boot/initrd.img-* | sort -V | tail -n 1)" "$IMAGE/casper/initrd"
chroot "$CHROOT" dpkg-query -W --showformat='${Package} ${Version}\n' > "$IMAGE/casper/filesystem.manifest"
printf '%s' "$(du -sx --block-size=1 "$CHROOT" | cut -f1)" > "$IMAGE/casper/filesystem.size"
printf '%s\n' "$DISTRO_TITLE" > "$IMAGE/.disk/info"
printf 'https://ubuntu.com/\n' > "$IMAGE/.disk/release_notes_url"

log_phase "[6/9] Mengompres sistem berkas menjadi SquashFS (zstd)"
mksquashfs "$CHROOT" "$IMAGE/casper/filesystem.squashfs" -comp zstd -e boot
rm -rf "$CHROOT"

log_phase "[7/9] Menulis konfigurasi bootloader GRUB & checksum internal"
cat << 'EOF' > "$IMAGE/boot/grub/grub.cfg"
set default="0"
set timeout=5
set menu_color_normal=white/black
set menu_color_highlight=black/light-cyan

menuentry "TI-Lite Ubuntu 24.04 LTS (Live & Persistent)" {
    linux /casper/vmlinuz boot=casper persistent quiet splash ---
    initrd /casper/initrd
}
menuentry "TI-Lite Ubuntu 24.04 LTS - Safe Graphics (nomodeset)" {
    linux /casper/vmlinuz boot=casper persistent nomodeset ---
    initrd /casper/initrd
}
EOF

(
  cd "$IMAGE"
  find . -type f ! -name "md5sum.txt" ! -path "./boot/grub/*" -print0 | xargs -0 md5sum > md5sum.txt
)

log_phase "[8/9] Membungkus citra ISO bootable BIOS/UEFI & membuat SHA-256"
grub-mkrescue -o "$ISO_NAME" "$IMAGE"
chmod 644 "$ISO_NAME"
sha256sum "$ISO_NAME" > "${ISO_NAME}.sha256"
chmod 644 "${ISO_NAME}.sha256"
rm -rf "$WORKDIR"

log_phase "[9/9] RILIS SELESAI"
ls -lh "$ISO_NAME" "${ISO_NAME}.sha256"
cat "${ISO_NAME}.sha256"
