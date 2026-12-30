/// Makes a computer for agents out of a plain Debian, in Bash. Computers remember which text set
/// them up, so a change of any letter makes every one of them run it again.
pub const SETUP: &str = r##"#!/bin/bash
# What Starfen puts into a computer. This runs as root, and `$1` says what the computer is for:
#   desktop   Debian with a desktop and a browser
#   terminal  Debian with nothing but a terminal on its screen
#   own       whatever the user brought. If it knows apt, it gets a terminal on a screen too.
# `$2` says which one it is:
#   template  nobody uses it, and others become copies of it
#   new       the user brought it just now
#   again     it's in use, and an older Starfen did this. What's missing comes in, and the rest stays.
# Starfen reads some of the lines that this writes: `@get` and `@install` say how far it is, in
# percent, and `@screen` that there is a screen.
set -eu -o pipefail
kind=$1 which=$2

# The agent works as this user, who has no rights. Starfen looks after everything else.
id agent >/dev/null 2>&1 || useradd --create-home --shell /bin/bash agent
home=$(getent passwd agent | cut -d: -f6)
chmod 700 "$home"
if [ "$kind" = own ] && ! command -v apt-get >/dev/null; then
  exit 0
fi

# ---------- Software ----------

export DEBIAN_FRONTEND=noninteractive
cat > /etc/apt/apt.conf.d/80starfen <<'END'
Acquire::Retries "8";
APT::Install-Recommends "false";
DPkg::Lock::Timeout "300";
DPkg::Use-Pty "0";
// A package is of no use once it's installed. And hardly anybody looks for the code of all of Debian.
APT::Keep-Downloaded-Packages "false";
Acquire::IndexTargets::deb-src::Sources::KeepCompressed "true";
END

packages="ca-certificates curl git jq python3 python3-venv unzip zip
  tigervnc-standalone-server matchbox-window-manager xterm fonts-dejavu-core fonts-droid-fallback"
if [ "$kind" = desktop ]; then
  packages="ca-certificates curl git jq python3 python3-venv unzip zip
    tigervnc-standalone-server dbus-user-session xclip
    xfce4-session xfce4-settings xfce4-panel xfdesktop4 xfwm4 xfce4-terminal thunar mousepad
    chromium xdg-utils arc-theme adwaita-icon-theme librsvg2-common
    fonts-inter fonts-noto-cjk fonts-noto-color-emoji
    at-spi2-core gir1.2-atspi-2.0 python3-gi"
fi
missing=
for package in $packages; do
  state=$(dpkg-query --show --showformat='${db:Status-Status}' "$package" 2>/dev/null) || true
  [ "$state" = installed ] || missing="$missing $package"
done
get() {
  # Someone waits for a computer that's in use, and it also works without what's new.
  if [ "$which" = again ]; then
    timeout 60 apt-get -o Acquire::Retries=1 "$@"
  else
    apt-get "$@"
  fi
}
install() {
  # The last time may have broken off in the middle.
  dpkg --configure -a >/dev/null || return 1
  get update -qq || return 1
  # shellcheck disable=SC2086
  get install -y -q -o APT::Status-Fd=3 $missing 3>&1 >/dev/null |
    sed -un -e 's/^dlstatus:[^:]*:\([0-9]*\).*/@get \1/p' \
      -e 's/^pmstatus:[^:]*:\([0-9]*\).*/@install \1/p'
}
for try in 1 2 3 4 5; do
  [ -z "$missing" ] && break
  install && break
  [ "$which" = again ] && exit 1
  if [ "$try" = 5 ]; then
    # Nobody knows what else works in there, but commands do.
    [ "$kind" = own ] && exit 0
    exit 1
  fi
  sleep 3
done
apt-get clean

# ---------- The screen ----------

cat > /etc/systemd/system/screen.service <<'END'
[Unit]
Description=The screen
[Service]
User=agent
RuntimeDirectory=screen
ExecStart=/usr/bin/Xtigervnc :1 -rfbport -1 -rfbunixpath /run/screen/vnc.sock -rfbunixmode 0666 -SecurityTypes None -AlwaysShared -AcceptSetDesktopSize=0 -geometry 1280x800 -depth 24 -s 0 -dpms -desktop Computer
Restart=always
[Install]
WantedBy=multi-user.target
END

mkdir -p /etc/starfen
user=$(id -u agent)
cat > /etc/starfen/screen <<END
DISPLAY=:1
XDG_RUNTIME_DIR=/run/user/$user
DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$user/bus
END
begin="while [ ! -S /tmp/.X11-unix/X1 ]; do sleep .1; done; exec /usr/bin/xfce4-session"
if [ "$kind" != desktop ]; then
  begin="exec /etc/starfen/terminal"
  cat > /etc/starfen/terminal <<'END'
#!/bin/sh
# One terminal, as large as the screen.
while [ ! -S /tmp/.X11-unix/X1 ]; do sleep .1; done
matchbox-window-manager -use_titlebar no &
exec xterm -fa 'DejaVu Sans Mono' -fd 'Droid Sans Fallback' -fs 13 -bg '#10163f' -fg '#eef1ff' \
  -b 14 -bc +sb -u8 -T Terminal
END
  chmod 755 /etc/starfen/terminal
fi
cat > /etc/systemd/system/desktop.service <<END
[Unit]
Description=What is on the screen
Requires=screen.service
After=screen.service user@$user.service
Wants=user@$user.service
[Service]
User=agent
PAMName=login
WorkingDirectory=~
Environment=XDG_SESSION_TYPE=x11 XDG_CURRENT_DESKTOP=XFCE
EnvironmentFile=/etc/starfen/screen
ExecStart=/bin/sh -c '$begin'
Restart=always
[Install]
WantedBy=multi-user.target
END
loginctl enable-linger agent

# The name of this computer says nothing to anyone.
grep -q '^PS1=' "$home/.bashrc" 2>/dev/null ||
  echo "PS1='\[\e[1;36m\]\w\[\e[0m\] \$ '" >> "$home/.bashrc"
chown agent: "$home/.bashrc"

# ---------- The desktop ----------

if [ "$kind" = desktop ]; then
  cat > /etc/starfen/aurora.svg <<'END'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1280 800">
  <defs>
    <linearGradient id="sky" x2="0" y2="1"><stop stop-color="#141b4d"/><stop offset="1" stop-color="#22307a"/></linearGradient>
    <radialGradient id="a"><stop stop-color="#1AFF9B" stop-opacity=".75"/><stop offset="1" stop-color="#1AFF9B" stop-opacity="0"/></radialGradient>
    <radialGradient id="b"><stop stop-color="#9283FF" stop-opacity=".8"/><stop offset="1" stop-color="#9283FF" stop-opacity="0"/></radialGradient>
    <radialGradient id="c"><stop stop-color="#49EAF2" stop-opacity=".75"/><stop offset="1" stop-color="#49EAF2" stop-opacity="0"/></radialGradient>
  </defs>
  <rect width="1280" height="800" fill="url(#sky)"/>
  <ellipse cx="260" cy="200" rx="600" ry="400" fill="url(#a)"/>
  <ellipse cx="1080" cy="180" rx="620" ry="440" fill="url(#b)"/>
  <ellipse cx="740" cy="720" rx="760" ry="420" fill="url(#c)"/>
</svg>
END
  looks=/etc/xdg/xfce4/xfconf/xfce-perchannel-xml
  cat > $looks/xfce4-desktop.xml <<'END'
<?xml version="1.0" encoding="UTF-8"?>
<channel name="xfce4-desktop" version="1.0">
  <property name="backdrop" type="empty">
    <property name="screen0" type="empty">
      <property name="monitorVNC-0" type="empty">
        <property name="workspace0" type="empty">
          <property name="image-style" type="int" value="5"/>
          <property name="last-image" type="string" value="/etc/starfen/aurora.svg"/>
        </property>
      </property>
    </property>
  </property>
  <property name="desktop-icons" type="empty">
    <property name="style" type="int" value="0"/>
  </property>
</channel>
END
  cat > $looks/xsettings.xml <<'END'
<?xml version="1.0" encoding="UTF-8"?>
<channel name="xsettings" version="1.0">
  <property name="Net" type="empty">
    <property name="ThemeName" type="string" value="Arc"/>
    <property name="IconThemeName" type="string" value="Adwaita"/>
  </property>
  <property name="Gtk" type="empty">
    <property name="FontName" type="string" value="Inter 10"/>
  </property>
</channel>
END
  cat > $looks/xfwm4.xml <<'END'
<?xml version="1.0" encoding="UTF-8"?>
<channel name="xfwm4" version="1.0">
  <property name="general" type="empty">
    <property name="theme" type="string" value="Arc"/>
    <property name="title_font" type="string" value="Inter Semi-Bold 10"/>
    <property name="use_compositing" type="bool" value="false"/>
    <property name="workspace_count" type="int" value="1"/>
    <property name="mousewheel_rollup" type="bool" value="false"/>
    <property name="scroll_workspaces" type="bool" value="false"/>
  </property>
</channel>
END
  cat > $looks/xfce4-terminal.xml <<'END'
<?xml version="1.0" encoding="UTF-8"?>
<channel name="xfce4-terminal" version="1.0">
  <property name="misc-show-unsafe-paste-dialog" type="bool" value="false"/>
  <property name="misc-default-geometry" type="string" value="120x32"/>
  <property name="color-background" type="string" value="#10163f"/>
  <property name="color-foreground" type="string" value="#eef1ff"/>
</channel>
END
  cat > $looks/xfce4-panel.xml <<'END'
<?xml version="1.0" encoding="UTF-8"?>
<channel name="xfce4-panel" version="1.0">
  <property name="configver" type="int" value="2"/>
  <property name="panels" type="array">
    <value type="int" value="1"/>
    <property name="panel-1" type="empty">
      <property name="position" type="string" value="p=8;x=640;y=778"/>
      <property name="position-locked" type="bool" value="true"/>
      <property name="length" type="double" value="100"/>
      <property name="size" type="uint" value="44"/>
      <property name="plugin-ids" type="array">
        <value type="int" value="1"/>
        <value type="int" value="2"/>
        <value type="int" value="3"/>
        <value type="int" value="4"/>
        <value type="int" value="5"/>
        <value type="int" value="6"/>
      </property>
    </property>
  </property>
  <property name="plugins" type="empty">
    <property name="plugin-1" type="string" value="launcher">
      <property name="items" type="array"><value type="string" value="chromium.desktop"/></property>
    </property>
    <property name="plugin-2" type="string" value="launcher">
      <property name="items" type="array"><value type="string" value="xfce4-terminal.desktop"/></property>
    </property>
    <property name="plugin-3" type="string" value="launcher">
      <property name="items" type="array"><value type="string" value="thunar.desktop"/></property>
    </property>
    <property name="plugin-4" type="string" value="tasklist"/>
    <property name="plugin-5" type="string" value="separator">
      <property name="expand" type="bool" value="true"/>
      <property name="style" type="uint" value="0"/>
    </property>
    <property name="plugin-6" type="string" value="clock">
      <property name="digital-layout" type="uint" value="3"/>
      <property name="digital-time-format" type="string" value=" %H:%M  "/>
    </property>
  </property>
</channel>
END

  # The browser keeps no passwords, so nobody finds them there later. Who is signed in stays.
  mkdir -p /etc/chromium/policies/managed
  cat > /etc/chromium/policies/managed/starfen.json <<'END'
{
  "BrowserSignin": 0,
  "DefaultBrowserSettingEnabled": false,
  "MetricsReportingEnabled": false,
  "PasswordManagerEnabled": false,
  "PromotionsEnabled": false,
  "RestoreOnStartup": 1
}
END
  cat > /etc/chromium.d/starfen <<'END'
export CHROMIUM_FLAGS="$CHROMIUM_FLAGS --no-first-run --start-maximized --hide-crash-restore-bubble --password-store=basic --force-renderer-accessibility"
END

  # Programs say what can be pressed or filled in, so the agent doesn't have to guess that from a
  # picture. They only do it if someone wants to know. `parts.py` does.
  schemas=/usr/share/glib-2.0/schemas
  cat > $schemas/90_starfen.gschema.override <<'END'
[org.gnome.desktop.interface]
toolkit-accessibility=true
END
  /usr/lib/*/glib-2.0/glib-compile-schemas $schemas
fi

# ---------- Ready ----------

if [ "$kind" != own ]; then
  # The log may take a tenth of the disk otherwise, in every copy of it too.
  mkdir -p /etc/systemd/journald.conf.d
  printf '[Journal]\nSystemMaxUse=100M\n' > /etc/systemd/journald.conf.d/starfen.conf
fi
cat > /etc/systemd/system/tidy.service <<'END'
[Unit]
Description=What is made again in a moment goes when this is turned off
[Service]
Type=oneshot
RemainAfterExit=yes
# Debian writes these anew each day, and every copy of the disk would keep its own.
ExecStop=/bin/rm -f /var/cache/apt/pkgcache.bin /var/cache/apt/srcpkgcache.bin
[Install]
WantedBy=multi-user.target
END
systemctl daemon-reload
systemctl enable screen.service desktop.service tidy.service
if [ "$which" = template ]; then
  # No two computers have the same ID, and each has a log of its own.
  truncate --size 0 /etc/machine-id
  rm -rf /var/lib/dbus/machine-id /var/log/journal/*
  # What was there only for a while still takes room in the image, and would in all copies of it.
  fstrim / || true
else
  systemctl start tidy.service
  systemctl restart "user@$user.service" screen.service desktop.service
  echo @screen
fi
"##;
