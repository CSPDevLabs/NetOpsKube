#!/usr/bin/env bats

load '../../helpers/common.bash'

# bats test_tags=req:CLAB-01
@test "CGNAT deploy targets use matching SR-SIM 26.7 image and license defaults" {
  run make -C "$NETOPSKUBE_ROOT" -n deploy-clab-cgnat
  [ "$status" -eq 0 ]
  [[ "$output" == *"registry.srlinux.dev/pub/nokia_srsim:26.7.R1"* ]]
  [[ "$output" == *"srsim-lic-26.7.txt"* ]]
  [[ "$output" != *"srsim-lic-25.txt"* ]]

  run make -C "$NETOPSKUBE_ROOT" -n redeploy-clab-cgnat
  [ "$status" -eq 0 ]
  [[ "$output" == *"registry.srlinux.dev/pub/nokia_srsim:26.7.R1"* ]]
  [[ "$output" == *"srsim-lic-26.7.txt"* ]]
  [[ "$output" != *"srsim-lic-25.txt"* ]]
}

# bats test_tags=req:CLAB-01
@test "check-clab-prerequisites passes when image and license exist" {
  mock_docker_with_image
  local tmpdir="${BATS_TEST_TMPDIR:-${TMPDIR:-/tmp}/bats-$$}"
  mkdir -p "$tmpdir"
  local license="${tmpdir}/srsim-lic.txt"
  touch "$license"
  run make -C "$NETOPSKUBE_ROOT" check-clab-prerequisites SRSIM_LICENSE_FILE="$license"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Docker image"* ]]
  [[ "$output" == *"found."* ]]
  [[ "$output" == *"Nokia SROS license file found."* ]]
}

# bats test_tags=req:CLAB-01
@test "check-clab-prerequisites fails when license file is missing" {
  mock_docker_with_image
  local tmpdir="${BATS_TEST_TMPDIR:-${TMPDIR:-/tmp}/bats-$$}"
  mkdir -p "$tmpdir"
  run make -C "$NETOPSKUBE_ROOT" check-clab-prerequisites \
    SRSIM_LICENSE_FILE="${tmpdir}/missing-license.txt"
  [ "$status" -ne 0 ]
  [[ "$output" == *"license file"* ]]
  [[ "$output" == *"not found"* ]]
}
