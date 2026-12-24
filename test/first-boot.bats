#!/usr/bin/env bats

setup() {
  if [ "$(id -u)" -ne 0 ]; then
    skip "requires root to set file ownership and create fixture block nodes"
  fi
  export FIXTURE="$BATS_TEST_TMPDIR"
  export PATH="$FIXTURE/bin:$PATH"
  scripts="$BATS_TEST_DIRNAME/../home.admin/config.scripts"
  mkdir "$FIXTURE/bin"
}

prepare_tor() {
  if ! getent passwd debian-tor >/dev/null; then
    skip "requires the Debian Tor service account"
  fi
  mkdir -p "$FIXTURE"/{data,mnt,etc/tor,etc/systemd/system,lib/systemd/system}
  ln -s "$FIXTURE/data" "$FIXTURE/mnt/app-data"
  touch "$FIXTURE/etc/tor/torrc" "$FIXTURE/lib/systemd/system/tor@default.service"
  sed -e "s|/mnt/hdd|$FIXTURE/mnt|g" -e "s|/etc/tor|$FIXTURE/etc/tor|g" \
      -e "s|/etc/systemd|$FIXTURE/etc/systemd|g" -e "s|/lib/systemd|$FIXTURE/lib/systemd|g" \
      -e "s|/etc/logrotate.d/raspiblitz-tor|$FIXTURE/logrotate|g" \
      -e "s|/run/raspiblitz-tor-enable.lock|$FIXTURE/tor-enable.lock|g" \
      "$scripts/tor.install.sh" >"$FIXTURE/tor.install.sh"
  cat >"$FIXTURE/bin/sudo" <<'SH'
#!/bin/bash
if [[ "$*" == *"/home/admin/assets/raspiblitz-tor.logrotate "* ]]; then
  exit 0
fi
if [ "$1" = -u ]; then
  shift 2
fi
exec "$@"
SH
  cat >"$FIXTURE/bin/systemctl" <<'SH'
#!/bin/bash
printf '%s\n' "$*" >>"$FIXTURE/systemctl"
case "$1" in
  is-failed) exit 1 ;;
  restart)
    test "$(stat -c '%U:%G:%a' "$FIXTURE/data/tor/notice.log")" = debian-tor:debian-tor:640 &&
      test "$(stat -c '%U:%G:%a' "$FIXTURE/data/tor/info.log")" = debian-tor:debian-tor:640
    ;;
  *) exit 0 ;;
esac
SH
  chmod +x "$FIXTURE/bin/"*
}

@test "Tor starts with missing logs and concurrent retries preserve their contents" {
  prepare_tor
  run bash "$FIXTURE/tor.install.sh" enable
  [ "$status" -eq 0 ]
  [ "$(stat -c '%U:%G:%a' "$FIXTURE/data/tor")" = debian-tor:debian-tor:700 ]
  [ "$(stat -c '%U:%G:%a' "$FIXTURE/data/tor/sys")" = debian-tor:debian-tor:700 ]
  [ "$(stat -c '%U:%G' "$FIXTURE/data/tor/torrc.d")" = root:root ]
  grep -Fxq 'enable tor.service' "$FIXTURE/systemctl"
  grep -Fxq 'restart tor@default' "$FIXTURE/systemctl"

  printf 'existing log\n' >"$FIXTURE/data/tor/notice.log"
  chown root:root "$FIXTURE/data/tor/notice.log"
  bash "$FIXTURE/tor.install.sh" enable >"$FIXTURE/first-retry" 2>&1 &
  first_retry=$!
  run bash "$FIXTURE/tor.install.sh" enable
  [ "$status" -eq 0 ]
  wait "$first_retry"
  [ "$(cat "$FIXTURE/data/tor/notice.log")" = 'existing log' ]
}

@test "Tor enable stops before starting the service if a log is not a regular file" {
  prepare_tor
  mkdir "$FIXTURE/data/tor"
  chown debian-tor:debian-tor "$FIXTURE/data/tor"
  chmod 700 "$FIXTURE/data/tor"
  ln -s "$FIXTURE/other-file" "$FIXTURE/data/tor/notice.log"
  run bash "$FIXTURE/tor.install.sh" enable
  [ "$status" -ne 0 ]
  [ ! -e "$FIXTURE/other-file" ]
  [ ! -e "$FIXTURE/systemctl" ]
  [ "$(stat -c '%U:%G:%a' "$FIXTURE/data/tor")" = debian-tor:debian-tor:700 ]
}

@test "the resize job uses the device mounted at boot and retries a failed resize" {
  mkdir -p "$FIXTURE/dev/block" "$FIXTURE/etc/init.d"
  mknod "$FIXTURE/dev/block/8:18" b 8 18
  job="$FIXTURE/etc/init.d/resize2fs_once"
  printf 'resize2fs "/dev/sda2"\n' >"$job"
  sed -e "s|/etc/init.d/|$FIXTURE/etc/init.d/|g" -e "s|/dev/block/|$FIXTURE/dev/block/|g" \
      "$scripts/blitz.bootdrive.sh" >"$FIXTURE/bootdrive.sh"
  cat >"$FIXTURE/bin/findmnt" <<'SH'
#!/bin/bash
test "$*" = '-nro MAJ:MIN --mountpoint / --types ext4' && echo 8:18
SH
  cat >"$FIXTURE/bin/resize2fs" <<'SH'
#!/bin/bash
printf '%s\n' "$1" >>"$FIXTURE/resizes"
test "${FAIL_RESIZE:-0}" = 0
SH
  cat >"$FIXTURE/bin/update-rc.d" <<'SH'
#!/bin/bash
echo "$*" >>"$FIXTURE/cleanup"
SH
  chmod +x "$FIXTURE/bin/"*

  run env FAIL_RESIZE=1 bash "$FIXTURE/bootdrive.sh" resize-root
  [ "$status" -ne 0 ]
  [ -f "$job" ]
  [ ! -e "$FIXTURE/cleanup" ]

  run bash "$FIXTURE/bootdrive.sh" resize-root
  [ "$status" -eq 0 ]
  [ ! -e "$job" ]
  [ "$(sort -u "$FIXTURE/resizes")" = "$FIXTURE/dev/block/8:18" ]
  [ "$(cat "$FIXTURE/cleanup")" = '-f resize2fs_once remove' ]
}


@test "Fatpack pauses for a PiKVM reboot and resumes only after the resize job clears" {
  local admin="$FIXTURE/home/admin" fat="$FIXTURE/fatpack"
  mkdir -p "$admin"/{config.scripts,raspiblitz} "$FIXTURE"/{boot/firmware,etc/init.d,etc/systemd/system}
  mkdir -p "$FIXTURE"/sys/{class/block,block/sda/{sda2,device}}
  ln -s "$FIXTURE/sys/block/sda/sda2" "$FIXTURE/sys/class/block/sda2"
  echo PiKVM >"$FIXTURE/sys/block/sda/device/vendor"
  echo "Flash Drive" >"$FIXTURE/sys/block/sda/device/model"
  sed -e "s|/home/admin|$admin|g" -e "s|/boot|$FIXTURE/boot|g" \
      -e "s|/etc/|$FIXTURE/etc/|g" -e "s|/sys/|$FIXTURE/sys/|g" \
      "$scripts/blitz.fatpack.sh" >"$fat"
  printf '#!/bin/sh\nexec "$@"\n' >"$FIXTURE/bin/sudo"
  printf '#!/bin/sh\necho "/dev/sda2 on / type ext4 (rw)"\n' >"$FIXTURE/bin/mount"
  printf '#!/bin/sh\ntouch "$FIXTURE/reboot"\n' >"$FIXTURE/bin/shutdown"
  printf '#!/bin/sh\nexit 0\n' >"$admin/config.scripts/blitz.display.sh"
  printf '#!/bin/sh\ntouch "$FIXTURE/install"\nexit 1\n' >"$admin/config.scripts/bonus.nodejs.sh"
  cat >"$admin/raspiblitz/build_sdcard.sh" <<'SH'
#!/bin/sh
echo "defaultAPIuser=u defaultAPIrepo=r defaultWEBUIuser=u defaultWEBUIrepo=r"
SH
  cat >"$admin/config.scripts/blitz.bootdrive.sh" <<'SH'
#!/bin/sh
case "$1" in
  status) echo "rootPartitionBytes=$(cat "$FIXTURE/bytes")" ;;
  fsexpand)
    [ ! -f "$FIXTURE/fail" ] || exit 1
    touch "$FIXTURE/etc/systemd/system/resize2fs_once.service"
    touch "$FIXTURE/etc/init.d/resize2fs_once"
    ;;
  *) exit 1 ;;
esac
SH
  chmod +x "$FIXTURE"/bin/* "$admin"/config.scripts/*.sh
  echo fsexpanded=0 >"$admin/raspiblitz.info"
  echo 25224544256 >"$FIXTURE/bytes"

  touch "$FIXTURE/fail"
  run bash "$fat"
  [ "$status" -ne 0 ]
  [[ "$output" != *"neededReboot=1"* ]]
  [ ! -e "$FIXTURE/boot/firmware/stop" ]
  [ ! -e "$FIXTURE/install" ]
  rm "$FIXTURE/fail"

  run bash "$fat"
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"neededReboot=1"* && "$output" == *"resumeCommand='fatpack'"* ]]
  [ -f "$FIXTURE/boot/firmware/stop" ]
  [ ! -e "$FIXTURE/reboot" ]
  [ ! -e "$FIXTURE/install" ]

  echo 68174217216 >"$FIXTURE/bytes"
  run bash "$fat"
  [ "$status" -ne 0 ]
  [[ "$output" == *"journalctl -u resize2fs_once.service"* ]]
  [ ! -e "$FIXTURE/install" ]

  rm "$FIXTURE/etc/init.d/resize2fs_once"
  run bash "$fat"
  [ -f "$FIXTURE/install" ]
}
