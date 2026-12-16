#!/usr/bin/env bats

load '../../helpers/common.bash'

# bats test_tags=req:NET-01
@test "GITEA_IP derives from KinD prefix and ingress host octet" {
  [ "$(make_var GITEA_IP KIND_NET_PREFIX=172.30.0)" = "172.30.0.100" ]
  [ "$(make_var GITEA_IP KIND_NET_PREFIX=172.19.0)" = "172.19.0.100" ]
}

# bats test_tags=req:NET-01
@test "GITEA_SSH_HOST derives from KinD prefix and Gitea SSH host octet" {
  [ "$(make_var GITEA_SSH_HOST KIND_NET_PREFIX=172.30.0)" = "172.30.0.102" ]
  [ "$(make_var GITEA_SSH_HOST KIND_NET_PREFIX=172.19.0)" = "172.19.0.102" ]
}

# bats test_tags=req:CFG-01
@test "KinD LB host octets use expected defaults" {
  [ "$(make_var KIND_LB_INGRESS_HOST)" = "100" ]
  [ "$(make_var KIND_LB_GITEA_SSH_HOST)" = "102" ]
  [ "$(make_var KIND_LB_BNG_SYSLOG_HOST)" = "101" ]
  [ "$(make_var KIND_LB_DIA_SYSLOG_HOST)" = "103" ]
  [ "$(make_var KIND_LB_CGNAT_SYSLOG_HOST)" = "104" ]
}

# bats test_tags=req:CFG-01
@test "Gitea and GitOps Makefile defaults are set" {
  [ "$(make_var GITEA_HOST)" = "portal.nok.local" ]
  [ "$(make_var GITEA_HTTP_PATH)" = "/gitea" ]
  [ "$(make_var KPT_REPO_BRANCH)" = "main" ]
  [ "$(make_var KIND_LB_DEFAULT_PREFIX)" = "172.18.0" ]
  [ "$(make_var KIND_LB_POOL_START)" = "100" ]
  [ "$(make_var KIND_LB_POOL_END)" = "120" ]
}

# bats test_tags=req:RCP-01
@test "CG-NAT package install and manifest staging do not require NetOpsKube overlays" {
  run make -C "$NETOPSKUBE_ROOT" -n install-cgnat-pkg
  [ "$status" -eq 0 ]
  [[ "$output" != *"apply-kpt-overlays"* ]]
  [[ "$output" == *"configure-sdcio-kpt"* ]]

  run make -C "$NETOPSKUBE_ROOT" -n stage-cgnat-manifests
  [ "$status" -eq 0 ]
  [[ "$output" == *"stage-cgnat-manifests"* || "$output" == *"stage-recipe-manifests.sh"* ]]
}

# bats test_tags=req:RCP-01
@test "CG-NAT Flux source creation does not pass unsupported wait flag" {
  run make -C "$NETOPSKUBE_ROOT" -n flux-create-cgnat-source
  [ "$status" -eq 0 ]
  [[ "$output" == *"create source git"* ]]
  [[ "$output" != *"--wait=false"* ]]
  [[ "$output" != *"--wait"* ]]
}

# bats test_tags=req:RCP-01
@test "CG-NAT try target uses an existing Gitea auth annotation target" {
  run make -C "$NETOPSKUBE_ROOT" -n try-nok-cgnat KEYCLOAK_ENABLED=NO
  [ "$status" -eq 0 ]
  [[ "$output" != *"No rule to make target 'annotate-auth-ingress-gitea'"* ]]
  run grep -F "try-nok-cgnat: install-cgnat-pkg gitops-cgnat-kustomization portal-enable-cgnat" "$NETOPSKUBE_ROOT/make/cgnat.mk"
  [ "$status" -eq 0 ]
  run grep -F "annotate-auth-ingress-gitea" "$NETOPSKUBE_ROOT/make/cgnat.mk"
  [ "$status" -ne 0 ]
}

# bats test_tags=req:RCP-01
@test "CG-NAT post-deploy discovers linux hosts instead of fixed cpe2 or lan3 names" {
  run grep -E 'cpe2|cpe3|lan2|lan3' "$NETOPSKUBE_ROOT/scripts/cgnat-post-deploy.sh"
  [ "$status" -ne 0 ]
  run grep -F "docker ps --format" "$NETOPSKUBE_ROOT/scripts/cgnat-post-deploy.sh"
  [ "$status" -eq 0 ]
}

# bats test_tags=req:TOOL-01
@test "check-tools includes the pinned Bats executable" {
  [ "$(make_var BATS_VERSION)" = "1.11.1" ]
  [ "$(make_var BATS)" = "${NETOPSKUBE_ROOT}/tools/bats/bin/bats" ]
}
