#!/usr/bin/env bats

setup() {
  export FIXTURE="$BATS_TEST_TMPDIR"
  export computerType=raspberrypi installDeviceActive=1 bootFromSD=0 combinedDataStorage=0
  export storageDevice=sdb storageMountedPath="$FIXTURE/disk_storage"
  export dataMountedPath="$FIXTURE/disk_data" systemMountedPath="" dataConfigFound=1
  mkdir -p "$storageMountedPath" "$dataMountedPath/app-data"
  touch "$dataMountedPath/app-data/raspiblitz.conf"
  sed -n '/^    # Initialize systemCopy flag/,/^    # no system copy on RaspberryPi/{p;}' \
    "$BATS_TEST_DIRNAME/../home.admin/config.scripts/blitz.data.sh" |
    sed "s|/mnt/disk_|$FIXTURE/disk_|g" > "$FIXTURE/scenario"
  printf '\nprintf "scenario=%%s copy=%%s\\n" "$scenario" "$systemCopy"\n' >> "$FIXTURE/scenario"
}

@test "an installed Pi boots from active USB with separately mounted DATA and STORAGE" {
  run bash "$FIXTURE/scenario"
  [ "$status" -eq 0 ]
  [ "$output" = "scenario=ready copy=0" ]
}

@test "unmounted data still offers the recovery path" {
  export dataMountedPath="" storageMountedPath=""
  run bash "$FIXTURE/scenario"
  [ "$status" -eq 0 ]
  [ "$output" = "scenario=recover copy=1" ]
}

@test "an inactive installer or missing DATA config cannot mark the system ready" {
  run env installDeviceActive=0 bash "$FIXTURE/scenario"
  [ "$status" -eq 0 ]
  [ "$output" = "scenario=error:unknown-state copy=0" ]
  rm "$dataMountedPath/app-data/raspiblitz.conf"
  run bash "$FIXTURE/scenario"
  [ "$status" -eq 0 ]
  [ "$output" = "scenario=error:unknown-state copy=0" ]
}

@test "separately recognized SYSTEM on Proxmox and combined Pi layout remain ready" {
  run env computerType=vm installDeviceActive=0 systemMountedPath=/ bash "$FIXTURE/scenario"
  [ "$status" -eq 0 ]
  [ "$output" = "scenario=ready copy=0" ]
  run env combinedDataStorage=1 dataMountedPath= bash "$FIXTURE/scenario"
  [ "$status" -eq 0 ]
  [ "$output" = "scenario=ready copy=0" ]
}
