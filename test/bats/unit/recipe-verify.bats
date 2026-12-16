#!/usr/bin/env bats

load '../../helpers/common.bash'

# bats test_tags=req:HELP-01
@test "recipe-verify targets are listed in help-recipe-verify" {
  run make -C "$NETOPSKUBE_ROOT" help-recipe-verify
  [ "$status" -eq 0 ]
  [[ "$output" == *"verify-recipe-bng"* ]]
  [[ "$output" == *"verify-recipe-dia"* ]]
  [[ "$output" == *"verify-recipe-cgnat"* ]]
  [[ "$output" == *"verify-recipe-pods"* ]]
  [[ "$output" == *"verify-recipe-metrics"* ]]
  [[ "$output" == *"verify-recipe-controller"* ]]
  [[ "$output" == *"verify-recipe-resources"* ]]
}

# bats test_tags=req:RCP-01
@test "verify-recipe fails for unknown recipe name" {
  run make -C "$NETOPSKUBE_ROOT" verify-recipe NOK_RECIPE=unknown 2>&1
  [ "$status" -ne 0 ]
  [[ "$output" == *"NOK_RECIPE must be bng, dia, or cgnat"* ]]
}

# bats test_tags=req:RCP-01
@test "verify-recipe fails for invalid verification level" {
  run make -C "$NETOPSKUBE_ROOT" verify-recipe-level-check NOK_RECIPE_VERIFY_LEVEL=invalid 2>&1
  [ "$status" -ne 0 ]
  [[ "$output" == *"NOK_RECIPE_VERIFY_LEVEL must be install or full"* ]]
}

# bats test_tags=req:RCP-01
@test "verify-recipe-bng rejects invalid verification level" {
  run make -C "$NETOPSKUBE_ROOT" verify-recipe-bng NOK_RECIPE_VERIFY_LEVEL=invalid 2>&1
  [ "$status" -ne 0 ]
  [[ "$output" == *"NOK_RECIPE_VERIFY_LEVEL must be install or full"* ]]
}

# bats test_tags=req:RCP-01
@test "verify-recipe-dia rejects invalid verification level" {
  run make -C "$NETOPSKUBE_ROOT" verify-recipe-dia NOK_RECIPE_VERIFY_LEVEL=invalid 2>&1
  [ "$status" -ne 0 ]
  [[ "$output" == *"NOK_RECIPE_VERIFY_LEVEL must be install or full"* ]]
}

# bats test_tags=req:RCP-01
@test "full verification stops when subscription verification fails" {
  local fixture="${BATS_TEST_TMPDIR}/Makefile"
  cat > "$fixture" <<EOF
include ${NETOPSKUBE_ROOT}/make/recipe-verify.mk
check-tools:
verify-recipe-controller verify-recipe-pods verify-recipe-resources verify-recipe-portal-health verify-recipe-prometheus-ready:
	@:
verify-recipe-gnmic-subscriptions:
	@echo SUBSCRIPTION_CHECK_FAILED; exit 1
verify-recipe-metrics:
	@echo METRICS_CHECK_RAN
EOF
  run make -f "$fixture" verify-recipe NOK_RECIPE=bng NOK_RECIPE_VERIFY_LEVEL=full \
    KUBECTL=/bin/true MAKE="make -f $fixture"
  [ "$status" -ne 0 ]
  [[ "$output" == *"SUBSCRIPTION_CHECK_FAILED"* ]]
  [[ "$output" != *"METRICS_CHECK_RAN"* ]]
  [[ "$output" != *"All full-level checks passed"* ]]
}

# bats test_tags=req:RCP-01
@test "unrelated Make targets ignore the legacy RECIPE variable" {
  run env RECIPE=banana make -C "$NETOPSKUBE_ROOT" help
  [ "$status" -eq 0 ]
  [[ "$output" == *"Display this help message"* ]]
}

# bats test_tags=req:CFG-01
@test "NOK_VERIFY_BEFORE_PUBLISH defaults to no" {
  [ "$(make_var NOK_VERIFY_BEFORE_PUBLISH)" = "no" ]
}

# bats test_tags=req:CFG-01
@test "NOK_RECIPE_VERIFY_LEVEL defaults to install" {
  [ "$(make_var NOK_RECIPE_VERIFY_LEVEL)" = "install" ]
}

# bats test_tags=req:CFG-01
@test "FLUX_DIA_KUST_PREFIX defaults to dia-" {
  [ "$(make_var FLUX_DIA_KUST_PREFIX)" = "dia-" ]
}
