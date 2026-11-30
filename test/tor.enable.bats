#!/usr/bin/env bats

setup() {
  cd "$BATS_TEST_TMPDIR"
  export PATH="$PWD/bin:$PATH"
  export TOR_FIXTURE="$PWD"
  mkdir -p bin data/tor/torrc.d mnt etc/tor etc/systemd/system lib/systemd/system
  ln -s "$PWD/data" mnt/app-data
  printf '# raspiblitz\n' >etc/tor/torrc
  printf '# Bridge\n' >data/tor/torrc.d/bridges
  chmod 600 data/tor/torrc.d/bridges
  touch lib/systemd/system/tor@default.service
  sed -e "s|/mnt/hdd|$PWD/mnt|g" -e "s|/etc/tor|$PWD/etc/tor|g" \
    -e "s|/etc/systemd|$PWD/etc/systemd|g" -e "s|/lib/systemd|$PWD/lib/systemd|g" \
    -e "s|/etc/logrotate.d/raspiblitz-tor|$PWD/logrotate|g" \
    "$BATS_TEST_DIRNAME/../home.admin/config.scripts/tor.install.sh" >tor.enable.sh
  cat >bin/sudo <<'SH'
#!/bin/bash
case "$1" in
  install) exit 0 ;;
  chown)
    printf '%s\n' "$*" >>"$TOR_FIXTURE/operations"
    [ "${FAIL_OWNERSHIP:-0}" = 0 ]
    ;;
  *) exec "$@" ;;
esac
SH
  cat >bin/systemctl <<'SH'
#!/bin/bash
printf 'systemctl %s\n' "$*" >>"$TOR_FIXTURE/operations"
case "$1" in
  is-failed) [ "${TOR_FAILED:-0}" = 1 ] ;;
  *) exit 0 ;;
esac
SH
  chmod +x bin/*
}

@test "Tor ownership is set before enabling and restarting the instance" {
  run bash tor.enable.sh enable
  [ "$status" -eq 0 ]
  root_scope=$(grep 'chown .* root:root ' operations)
  [[ "$root_scope" == *"chown -h root:root $PWD/mnt/app-data/tor"* ]]
  [[ "$root_scope" == *"chown -hR root:root $PWD/mnt/app-data/tor/torrc.d"* ]]
  ! grep -Fxq "chown -hR root:root $PWD/mnt/app-data/tor" operations
  [ "$(stat -c %a data/tor/sys)" = 700 ]
  [ "$(stat -c %a data/tor/torrc.d/bridges)" = 644 ]
  grep -Fxq "systemctl enable tor@default" operations
  ! grep -Fxq "systemctl reset-failed tor@default" operations
  [ "$(tail -n 1 operations)" = "systemctl restart tor@default" ]
}

@test "an instance that reached its start limit is reset before one restart" {
  export TOR_FAILED=1
  run bash tor.enable.sh enable
  [ "$status" -eq 0 ]
  [ "$(tail -n 2 operations)" = $'systemctl reset-failed tor@default\nsystemctl restart tor@default' ]
  [ "$(grep -c '^systemctl restart tor@default$' operations)" -eq 1 ]
}

@test "ownership failure stops before enabling or restarting Tor" {
  export FAIL_OWNERSHIP=1
  run bash tor.enable.sh enable
  [ "$status" -ne 0 ]
  ! grep -Eq '^systemctl (enable|restart) ' operations
}
