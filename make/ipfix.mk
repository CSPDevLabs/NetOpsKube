# ============================================================================
# IPFIX Deployment
#
# Deploys the IPFIX flow-monitoring pipeline into an existing KinD Kubernetes
# cluster.
#
# Components:
#   - Namespace:      nok-ipfix
#   - GoFlow2:        IPFIX collector and Kafka producer
#   - Kafka:          Flow-event streaming
#   - PostgreSQL:     Flow-record persistence
#   - Consumer:       Kafka-to-PostgreSQL processing
#
# Usage:
#   make deploy-ipfix CLUSTER_ID=bng-1
#   make status-ipfix
# ============================================================================

# ----------------------------------------------------------------------------
# Configuration
# ----------------------------------------------------------------------------

IPFIX_ENABLED ?= NO

# Optional source-NAT exemption for Containerlab-based router labs.
# Disabled by default; physical routers normally do not need this rule.
IPFIX_CONTAINERLAB_NAT ?= NO
IPFIX_CONTAINERLAB_SOURCE_CIDR ?= 172.21.20.0/24

IPFIX_REPO_URL ?= https://github.com/CSPDevLabs/ipfix-consumer.git
IPFIX_DIR ?= $(NOK_KPT_DIR)/nok-ipfix
IPFIX_NAMESPACE ?= nok-ipfix

IPFIX_CONFIG_FILE ?= $(IPFIX_DIR)/clusters.conf
IPFIX_GENERATOR_SCRIPT ?= $(IPFIX_DIR)/scripts/generate-ipfix-manifests.sh
IPFIX_TEST_SCRIPT ?= $(IPFIX_DIR)/tests/run-integration-tests.sh

IPFIX_KAFKA_READY_TIMEOUT ?= 300s
IPFIX_POSTGRES_READY_TIMEOUT ?= 180s
IPFIX_JOB_TIMEOUT ?= 180s
IPFIX_DEPLOYMENT_TIMEOUT ?= 300s

KAFKA_CONSUMER_ASSIGNMENT_RETRIES ?= 30
KAFKA_CONSUMER_ASSIGNMENT_INTERVAL ?= 5

# Kafka KRaft configuration
IPFIX_KAFKA_CONFIGMAP ?= kafka-config
IPFIX_KAFKA_CONTROLLER_STATEFULSET ?= kafka-controller
IPFIX_KAFKA_BROKER_STATEFULSET ?= kafka-broker
IPFIX_KAFKA_SERVICE ?= kafka

# PostgreSQL
IPFIX_POSTGRES_SECRET ?= ipfix-postgres-secret
IPFIX_POSTGRES_HEADLESS_SERVICE ?= ipfix-postgres-headless
IPFIX_POSTGRES_STATEFULSET ?= ipfix-postgres
IPFIX_POSTGRES_SERVICE ?= ipfix-postgres

# PostgreSQL exporter
IPFIX_POSTGRES_EXPORTER_SECRET ?= postgres-exporter-credentials
IPFIX_POSTGRES_EXPORTER_DEPLOYMENT ?= postgres-exporter
IPFIX_POSTGRES_EXPORTER_SERVICE ?= postgres-exporter
IPFIX_POSTGRES_EXPORTER_SERVICEMONITOR_MANIFEST ?= $(IPFIX_DIR)/postgres/postgres-exporter-servicemonitor.yaml

# Shared GoFlow2 metrics ServiceMonitor
IPFIX_GOFLOW_METRICS_SERVICEMONITOR_MANIFEST ?= $(IPFIX_DIR)/goflow/goflow-metrics-servicemonitor.yaml

IPFIX_SCHEMA_JOB ?= ipfix-postgres-schema
IPFIX_DLQ_JOB ?= kafka-create-topic-ipfix-dlq

IPFIX_CONSUMER_DEPLOYMENT ?= ipfix-consumer

# ----------------------------------------------------------------------------
# Generated Manifest Patterns
# ----------------------------------------------------------------------------

IPFIX_GENERATED_GOFLOW_DEPLOYMENTS ?= $(IPFIX_DIR)/goflow/deployment-*.yaml
IPFIX_GENERATED_GOFLOW_SERVICES ?= $(IPFIX_DIR)/goflow/service-*.yaml
IPFIX_GENERATED_GOFLOW_METRICS_SERVICES ?= $(IPFIX_DIR)/goflow/goflow-*-metrics-service.yaml
IPFIX_GENERATED_KAFKA_TOPICS ?= $(IPFIX_DIR)/kafka/topic-ipfix-*.yaml

# ----------------------------------------------------------------------------
# KEDA configuration
# ----------------------------------------------------------------------------

IPFIX_KEDA_NAMESPACE ?= keda
IPFIX_KEDA_MANIFEST_URL ?= https://github.com/kedacore/keda/releases/download/v2.18.2/keda-2.18.2.yaml
IPFIX_KEDA_READY_TIMEOUT ?= 180s
IPFIX_KEDA_SCALEDOBJECT_MANIFEST ?= $(IPFIX_DIR)/consumer/ipfix-consumer-scaledobject.yaml
IPFIX_KEDA_SERVICEMONITOR_MANIFEST ?= $(IPFIX_DIR)/consumer/keda-operator-servicemonitor.yaml

# ----------------------------------------------------------------------------
# Generate IPFIX Manifests
# ----------------------------------------------------------------------------

.PHONY: generate-ipfix-manifests

generate-ipfix-manifests: ## Generate GoFlow2 and Kafka manifests from clusters.conf
	@set -eu; \
	echo ""; \
	echo "============================================================"; \
	echo " IPFIX: Generating cluster-specific manifests"; \
	echo "============================================================"; \
	if [ ! -f "$(IPFIX_CONFIG_FILE)" ] || [ ! -r "$(IPFIX_CONFIG_FILE)" ]; then \
		echo "[ERROR] Configuration file missing or unreadable: $(IPFIX_CONFIG_FILE)" >&2; \
		exit 1; \
	fi; \
	if [ ! -f "$(IPFIX_GENERATOR_SCRIPT)" ] || [ ! -r "$(IPFIX_GENERATOR_SCRIPT)" ]; then \
		echo "[ERROR] Generator script missing or unreadable: $(IPFIX_GENERATOR_SCRIPT)" >&2; \
		exit 1; \
	fi; \
	echo "--> IPFIX: Configuration: $(IPFIX_CONFIG_FILE)"; \
	echo "--> IPFIX: Generator: $(IPFIX_GENERATOR_SCRIPT)"; \
	bash "$(IPFIX_GENERATOR_SCRIPT)" "$(IPFIX_CONFIG_FILE)"; \
	echo ""; \
	echo "--> IPFIX: Manifest generation completed successfully"

# ----------------------------------------------------------------------------
# Prerequisite Checks
# ----------------------------------------------------------------------------

.PHONY: check-ipfix-prerequisites

check-ipfix-prerequisites: ## Validate generated IPFIX manifests, tools and Kubernetes connectivity
	@set -eu; \
	echo "--> IPFIX: Checking prerequisites"; \
	if ! command -v "$(firstword $(KUBECTL))" >/dev/null 2>&1; then \
		echo "[ERROR] kubectl command not found: $(KUBECTL)" >&2; \
		exit 1; \
	fi; \
	if [ ! -d "$(IPFIX_DIR)" ]; then \
		echo "[ERROR] IPFIX directory not found: $(IPFIX_DIR)" >&2; \
		exit 1; \
	fi; \
	for file in \
		"$(IPFIX_DIR)/goflow/namespace.yaml" \
		"$(IPFIX_DIR)/kafka/kafka-config.yaml" \
		"$(IPFIX_DIR)/kafka/kafka-controller.yaml" \
		"$(IPFIX_DIR)/kafka/kafka-broker.yaml" \
		"$(IPFIX_DIR)/kafka/topic-ipfix-dlq.yaml" \
		"$(IPFIX_DIR)/postgres/postgres-secret.yaml" \
		"$(IPFIX_DIR)/postgres/headless-service.yaml" \
		"$(IPFIX_DIR)/postgres/statefulset.yaml" \
		"$(IPFIX_DIR)/postgres/service.yaml" \
		"$(IPFIX_DIR)/postgres/postgres-schema.yaml" \
		"$(IPFIX_DIR)/postgres/postgres-exporter-secret.yaml" \
		"$(IPFIX_DIR)/postgres/postgres-exporter.yaml" \
		"$(IPFIX_DIR)/postgres/postgres-exporter-service.yaml" \
		"$(IPFIX_POSTGRES_EXPORTER_SERVICEMONITOR_MANIFEST)" \
		"$(IPFIX_GOFLOW_METRICS_SERVICEMONITOR_MANIFEST)" \
		"$(IPFIX_DIR)/consumer/deployment.yaml" \
		"$(IPFIX_KEDA_SCALEDOBJECT_MANIFEST)" \
		"$(IPFIX_KEDA_SERVICEMONITOR_MANIFEST)" \
		"$(IPFIX_DIR)/grafana/ipfix-pipeline-monitoring-grafanadashboard.yaml"; do \
		if [ ! -f "$$file" ]; then \
			echo "[ERROR] Required manifest not found: $$file" >&2; \
			exit 1; \
		fi; \
	done; \
	goflow_deployment_count=0; \
	for file in $(IPFIX_GENERATED_GOFLOW_DEPLOYMENTS); do \
		[ -f "$$file" ] || continue; \
		goflow_deployment_count=$$((goflow_deployment_count + 1)); \
	done; \
	goflow_service_count=0; \
	for file in $(IPFIX_GENERATED_GOFLOW_SERVICES); do \
		[ -f "$$file" ] || continue; \
		goflow_service_count=$$((goflow_service_count + 1)); \
	done; \
	goflow_metrics_service_count=0; \
	for file in $(IPFIX_GENERATED_GOFLOW_METRICS_SERVICES); do \
		[ -f "$$file" ] || continue; \
		goflow_metrics_service_count=$$((goflow_metrics_service_count + 1)); \
	done; \
	if [ "$$goflow_deployment_count" -eq 0 ]; then \
		echo "[ERROR] No generated GoFlow2 deployments found." >&2; \
		exit 1; \
	fi; \
	if [ "$$goflow_service_count" -ne "$$goflow_deployment_count" ]; then \
		echo "[ERROR] GoFlow2 deployment/service count mismatch." >&2; \
		exit 1; \
	fi; \
	if [ "$$goflow_metrics_service_count" -ne "$$goflow_deployment_count" ]; then \
		echo "[ERROR] GoFlow2 deployment/metrics-service count mismatch." >&2; \
		exit 1; \
	fi; \
	topic_count=0; \
	for file in $(IPFIX_GENERATED_KAFKA_TOPICS); do \
		[ -f "$$file" ] || continue; \
		topic_count=$$((topic_count + 1)); \
	done; \
	if [ "$$topic_count" -eq 0 ]; then \
		echo "[ERROR] No generated Kafka topic manifests found." >&2; \
		exit 1; \
	fi; \
	echo "--> IPFIX: GoFlow2 deployments: $$goflow_deployment_count"; \
	echo "--> IPFIX: GoFlow2 services: $$goflow_service_count"; \
	echo "--> IPFIX: GoFlow2 metrics services: $$goflow_metrics_service_count"; \
	echo "--> IPFIX: Kafka topic manifests: $$topic_count"; \
	echo "--> IPFIX: Checking Kubernetes API connectivity"; \
	$(KUBECTL) cluster-info >/dev/null; \
	echo "--> IPFIX: Prerequisites verified"

# ----------------------------------------------------------------------------
# KEDA Installation and Configuration
# ----------------------------------------------------------------------------

.PHONY: install-ipfix-keda configure-ipfix-keda

install-ipfix-keda: ## Install KEDA v2.18.2 and wait for readiness
	@set -eu; \
	echo ""; \
	echo "============================================================"; \
	echo " IPFIX: Installing KEDA"; \
	echo "============================================================"; \
	echo "--> IPFIX: Applying KEDA v2.18.2 release manifest"; \
	$(KUBECTL) apply --server-side -f "$(IPFIX_KEDA_MANIFEST_URL)"; \
	echo "--> IPFIX: Waiting for ScaledObject CRD"; \
	$(KUBECTL) wait \
		--for=condition=Established \
		crd/scaledobjects.keda.sh \
		--timeout="$(IPFIX_KEDA_READY_TIMEOUT)"; \
	echo "--> IPFIX: Waiting for KEDA deployments"; \
	$(KUBECTL) wait \
		--for=condition=Available \
		deployment \
		--all \
		-n "$(IPFIX_KEDA_NAMESPACE)" \
		--timeout="$(IPFIX_KEDA_READY_TIMEOUT)"; \
	echo "--> IPFIX: KEDA is ready"

configure-ipfix-keda: ## Apply IPFIX KEDA ScaledObject and ServiceMonitor
	@set -eu; \
	echo ""; \
	echo "============================================================"; \
	echo " IPFIX: Configuring KEDA monitoring and autoscaling"; \
	echo "============================================================"; \
	echo "--> IPFIX: Applying IPFIX consumer ScaledObject"; \
	$(KUBECTL) apply -f "$(IPFIX_KEDA_SCALEDOBJECT_MANIFEST)"; \
	echo "--> IPFIX: Applying KEDA operator ServiceMonitor"; \
	$(KUBECTL) apply -f "$(IPFIX_KEDA_SERVICEMONITOR_MANIFEST)"; \
	echo "--> IPFIX: KEDA configuration completed"

# ----------------------------------------------------------------------------
# Optional Containerlab source-NAT exemption
# ----------------------------------------------------------------------------

.PHONY: configure-ipfix-containerlab-nat

configure-ipfix-containerlab-nat: ## Ensure the Containerlab IPFIX NAT exemption is first in POSTROUTING
	@set -eu; \
	if [ "$(IPFIX_CONTAINERLAB_NAT)" != "YES" ]; then \
		echo "[INFO] Containerlab NAT configuration is disabled. Set IPFIX_CONTAINERLAB_NAT=YES to enable."; \
		exit 0; \
	fi; \
	cluster_id="$(CLUSTER_ID)"; \
	if [ -z "$$cluster_id" ]; then \
		echo "[ERROR] CLUSTER_ID is mandatory for Containerlab NAT configuration." >&2; \
		exit 1; \
	fi; \
	if [ ! -f "$(IPFIX_CONFIG_FILE)" ] || [ ! -r "$(IPFIX_CONFIG_FILE)" ]; then \
		echo "[ERROR] Configuration file missing or unreadable: $(IPFIX_CONFIG_FILE)" >&2; \
		exit 1; \
	fi; \
	cluster_values="$$(awk -F'|' -v id="$$cluster_id" ' \
		function trim(s) { \
			gsub(/^[[:space:]]+|[[:space:]]+$$/, "", s); \
			return s; \
		} \
		{ \
			sub(/\r$$/, ""); \
			if (trim($$0) == "" || trim($$0) ~ /^#/) next; \
			if (trim($$1) == id) { \
				if (NF != 4) { invalid = 1; next; } \
				count++; \
				ip = trim($$2); \
				port = trim($$4); \
				if (ip !~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$$/ || \
				    port !~ /^[1-9][0-9]*$$/ || length(port) > 5 || port + 0 > 65535) { \
					invalid = 1; \
					next; \
				} \
				octet_count = split(ip, octets, /\./); \
				if (octet_count != 4) { invalid = 1; next; } \
				for (j = 1; j <= 4; j++) { \
					if (octets[j] !~ /^(0|[1-9][0-9]*)$$/ || octets[j] + 0 > 255) invalid = 1; \
				} \
				if (octets[1] + 0 < 1 || octets[1] + 0 > 223 || \
				    octets[1] + 0 == 127 || \
				    (octets[1] + 0 == 169 && octets[2] + 0 == 254) || \
				    ip == "255.255.255.255") invalid = 1; \
			} \
		} \
		END { \
			if (invalid || count != 1) exit 1; \
			print ip "|" port; \
		} \
	' "$(IPFIX_CONFIG_FILE)")" || { \
		echo "[ERROR] Expected exactly one four-field configuration row for cluster '$$cluster_id' in clusters.conf." >&2; \
		exit 1; \
	}; \
	load_balancer_ip="$${cluster_values%%|*}"; \
	ipfix_port="$${cluster_values#*|}"; \
	if [ -z "$$load_balancer_ip" ] || [ -z "$$ipfix_port" ]; then \
		echo "[ERROR] Missing LoadBalancer IP or IPFIX port for cluster '$$cluster_id'." >&2; \
		exit 1; \
	fi; \
	if ! command -v sudo >/dev/null 2>&1; then \
		echo "[ERROR] sudo is required to configure the host iptables rule." >&2; \
		exit 1; \
	fi; \
	echo ""; \
	echo "============================================================"; \
	echo " IPFIX: Configuring Containerlab source-NAT exemption"; \
	echo "============================================================"; \
	echo "--> IPFIX: Cluster: $$cluster_id"; \
	echo "--> IPFIX: Destination: $$load_balancer_ip/32 UDP/$$ipfix_port"; \
	echo "--> IPFIX: Source subnet: $(IPFIX_CONTAINERLAB_SOURCE_CIDR)"; \
	first_rule="$$(sudo iptables -w -t nat -S POSTROUTING | sed -n '2p')"; \
	expected_rule="-A POSTROUTING -s $(IPFIX_CONTAINERLAB_SOURCE_CIDR) -d $$load_balancer_ip/32 -p udp -m udp --dport $$ipfix_port -j ACCEPT"; \
	if [ "$$first_rule" = "$$expected_rule" ]; then \
		echo "[SUCCESS] Exact IPFIX NAT exemption is already at POSTROUTING position 1. No changes made."; \
	else \
		echo "--> IPFIX: Ensuring exemption is at POSTROUTING position 1."; \
		sudo iptables -w -t nat -I POSTROUTING 1 \
			-s "$(IPFIX_CONTAINERLAB_SOURCE_CIDR)" \
			-d "$$load_balancer_ip/32" \
			-p udp --dport "$$ipfix_port" \
			-j ACCEPT; \
		echo "[SUCCESS] Containerlab NAT exemption inserted at POSTROUTING position 1."; \
	fi

# ----------------------------------------------------------------------------
# Main Deployment
# ----------------------------------------------------------------------------

.PHONY: deploy-ipfix

deploy-ipfix: ## Deploy one explicitly requested IPFIX cluster
	@set -eu; \
	if [ "$(IPFIX_ENABLED)" != "YES" ]; then \
		echo "[ERROR] IPFIX deployment is disabled. Set IPFIX_ENABLED=YES to enable."; \
		exit 1; \
	fi; \
	echo ""; \
	echo "============================================================"; \
	echo " IPFIX: Cluster-specific deployment"; \
	echo "============================================================"; \
	cluster_id="$(CLUSTER_ID)"; \
	case "$(IPFIX_CONTAINERLAB_NAT)" in \
		YES|NO) ;; \
		*) echo "[ERROR] IPFIX_CONTAINERLAB_NAT must be YES or NO." >&2; exit 1 ;; \
	esac; \
	if [ -z "$$cluster_id" ]; then \
		echo "[ERROR] CLUSTER_ID is mandatory."; \
		echo ""; \
		echo "Usage: make deploy-ipfix CLUSTER_ID=<cluster-id>"; \
		exit 1; \
	fi; \
	if ! printf '%s\n' "$$cluster_id" | grep -Eq '^[a-z0-9]([a-z0-9-]*[a-z0-9])?$$'; then \
		echo "[ERROR] Invalid cluster ID: $$cluster_id" >&2; \
		exit 1; \
	fi; \
	if [ "$${#cluster_id}" -gt 38 ]; then \
		echo "[ERROR] Cluster ID exceeds the maximum length of 38 characters." >&2; \
		exit 1; \
	fi; \
	echo "--> IPFIX: Requested cluster: $$cluster_id"; \
	if [ ! -f "$(IPFIX_CONFIG_FILE)" ] || [ ! -r "$(IPFIX_CONFIG_FILE)" ]; then \
		echo "[ERROR] Configuration file missing or unreadable: $(IPFIX_CONFIG_FILE)" >&2; \
		exit 1; \
	fi; \
	if ! awk -F'|' -v id="$$cluster_id" ' \
		function trim(s) { \
			gsub(/^[[:space:]]+|[[:space:]]+$$/, "", s); \
			return s; \
		} \
		{ \
			sub(/\r$$/, ""); \
			if (trim($$0) == "" || trim($$0) ~ /^#/) next; \
			if (NF == 4 && trim($$1) == id) found = 1; \
		} \
		END { exit !found } \
	' "$(IPFIX_CONFIG_FILE)"; then \
		echo "[ERROR] Cluster '$$cluster_id' does not exist in clusters.conf."; \
		echo "[ERROR] Add the cluster configuration before deployment."; \
		exit 1; \
	fi; \
	echo "--> IPFIX: Cluster found in clusters.conf"; \
	if [ "$(IPFIX_CONTAINERLAB_NAT)" = "YES" ]; then \
		$(MAKE) configure-ipfix-containerlab-nat CLUSTER_ID="$$cluster_id"; \
	else \
		echo "[INFO] Containerlab NAT configuration is disabled. Skipping host iptables changes."; \
	fi; \
	$(MAKE) generate-ipfix-manifests; \
	$(MAKE) check-ipfix-prerequisites; \
	$(MAKE) install-ipfix-keda; \
	deployment_file="$(IPFIX_DIR)/goflow/deployment-$$cluster_id.yaml"; \
	service_file="$(IPFIX_DIR)/goflow/service-$$cluster_id.yaml"; \
	metrics_service_file="$(IPFIX_DIR)/goflow/goflow-$$cluster_id-metrics-service.yaml"; \
	topic_file="$(IPFIX_DIR)/kafka/topic-ipfix-$$cluster_id.yaml"; \
	for file in "$$deployment_file" "$$service_file" "$$metrics_service_file" "$$topic_file"; do \
		if [ ! -f "$$file" ]; then \
			echo "[ERROR] Required cluster manifest not found: $$file" >&2; \
			exit 1; \
		fi; \
	done; \
	deployment_name=$$($(KUBECTL) create --dry-run=client \
		-f "$$deployment_file" \
		-o jsonpath='{.metadata.name}'); \
	service_name=$$($(KUBECTL) create --dry-run=client \
		-f "$$service_file" \
		-o jsonpath='{.metadata.name}'); \
	metrics_service_name=$$($(KUBECTL) create --dry-run=client \
		-f "$$metrics_service_file" \
		-o jsonpath='{.metadata.name}'); \
	topic_job_name=$$($(KUBECTL) create --dry-run=client \
		-f "$$topic_file" \
		-o jsonpath='{.metadata.name}'); \
	if [ -z "$$deployment_name" ] || \
	   [ -z "$$service_name" ] || \
	   [ -z "$$metrics_service_name" ] || \
	   [ -z "$$topic_job_name" ]; then \
		echo "[ERROR] Unable to determine resource names from cluster manifests." >&2; \
		exit 1; \
	fi; \
	echo ""; \
	echo "--> IPFIX: Deployment: $$deployment_name"; \
	echo "--> IPFIX: Service: $$service_name"; \
	echo "--> IPFIX: Metrics Service: $$metrics_service_name"; \
	echo "--> IPFIX: Kafka topic Job: $$topic_job_name"; \
	create_if_missing() { \
		resource_type="$$1"; \
		resource_name="$$2"; \
		manifest_file="$$3"; \
		if $(KUBECTL) get "$$resource_type" "$$resource_name" \
			-n "$(IPFIX_NAMESPACE)" >/dev/null 2>&1; then \
			echo "[INFO] $$resource_type/$$resource_name already exists. Skipping."; \
		else \
			echo "--> IPFIX: Creating $$resource_type/$$resource_name"; \
			$(KUBECTL) create -f "$$manifest_file"; \
		fi; \
	}; \
	ensure_job() { \
		job_name="$$1"; \
		manifest_file="$$2"; \
		failed="$$($(KUBECTL) get job "$$job_name" \
			-n "$(IPFIX_NAMESPACE)" \
			-o jsonpath='{.status.conditions[?(@.type=="Failed")].status}' \
			2>/dev/null || true)"; \
		if [ "$$failed" = "True" ]; then \
			echo "[INFO] Job $$job_name has Failed=True. Deleting it for retry."; \
			$(KUBECTL) delete job "$$job_name" \
				-n "$(IPFIX_NAMESPACE)" --wait=true; \
		fi; \
		create_if_missing job "$$job_name" "$$manifest_file"; \
		echo "--> IPFIX: Waiting for Job $$job_name"; \
		$(KUBECTL) wait \
			--for=condition=complete \
			job/"$$job_name" \
			-n "$(IPFIX_NAMESPACE)" \
			--timeout="$(IPFIX_JOB_TIMEOUT)"; \
	}; \
	resource_exists() { \
		$(KUBECTL) get "$$1" "$$2" -n "$(IPFIX_NAMESPACE)" >/dev/null 2>&1; \
	}; \
	deployment_exists=0; \
	service_exists=0; \
	metrics_service_exists=0; \
	postgres_exporter_secret_exists=0; \
	postgres_exporter_deployment_exists=0; \
	postgres_exporter_service_exists=0; \
	namespace_exists=0; \
	kafka_configmap_exists=0; \
	kafka_controller_exists=0; \
	kafka_broker_exists=0; \
	kafka_service_exists=0; \
	postgres_secret_exists=0; \
	postgres_headless_service_exists=0; \
	postgres_statefulset_exists=0; \
	postgres_service_exists=0; \
	consumer_deployment_exists=0; \
	$(KUBECTL) get namespace "$(IPFIX_NAMESPACE)" >/dev/null 2>&1 && namespace_exists=1 || true; \
	resource_exists configmap "$(IPFIX_KAFKA_CONFIGMAP)" && kafka_configmap_exists=1 || true; \
	resource_exists statefulset "$(IPFIX_KAFKA_CONTROLLER_STATEFULSET)" && kafka_controller_exists=1 || true; \
	resource_exists statefulset "$(IPFIX_KAFKA_BROKER_STATEFULSET)" && kafka_broker_exists=1 || true; \
	resource_exists service "$(IPFIX_KAFKA_SERVICE)" && kafka_service_exists=1 || true; \
	resource_exists secret "$(IPFIX_POSTGRES_SECRET)" && postgres_secret_exists=1 || true; \
	resource_exists service "$(IPFIX_POSTGRES_HEADLESS_SERVICE)" && postgres_headless_service_exists=1 || true; \
	resource_exists statefulset "$(IPFIX_POSTGRES_STATEFULSET)" && postgres_statefulset_exists=1 || true; \
	resource_exists service "$(IPFIX_POSTGRES_SERVICE)" && postgres_service_exists=1 || true; \
	resource_exists deployment "$(IPFIX_CONSUMER_DEPLOYMENT)" && consumer_deployment_exists=1 || true; \
	resource_exists deployment "$$deployment_name" && deployment_exists=1 || true; \
	resource_exists service "$$service_name" && service_exists=1 || true; \
	resource_exists service "$$metrics_service_name" && metrics_service_exists=1 || true; \
	resource_exists secret "$(IPFIX_POSTGRES_EXPORTER_SECRET)" && postgres_exporter_secret_exists=1 || true; \
	resource_exists deployment "$(IPFIX_POSTGRES_EXPORTER_DEPLOYMENT)" && postgres_exporter_deployment_exists=1 || true; \
	resource_exists service "$(IPFIX_POSTGRES_EXPORTER_SERVICE)" && postgres_exporter_service_exists=1 || true; \
	dlq_job_complete=0; \
	topic_job_complete=0; \
	schema_job_complete=0; \
	if [ "$$($(KUBECTL) get job "$(IPFIX_DLQ_JOB)" \
		-n "$(IPFIX_NAMESPACE)" \
		-o jsonpath='{.status.conditions[?(@.type=="Complete")].status}' \
		2>/dev/null || true)" = "True" ]; then \
		dlq_job_complete=1; \
	fi; \
	if [ "$$($(KUBECTL) get job "$$topic_job_name" \
		-n "$(IPFIX_NAMESPACE)" \
		-o jsonpath='{.status.conditions[?(@.type=="Complete")].status}' \
		2>/dev/null || true)" = "True" ]; then \
		topic_job_complete=1; \
	fi; \
	if [ "$$($(KUBECTL) get job "$(IPFIX_SCHEMA_JOB)" \
		-n "$(IPFIX_NAMESPACE)" \
		-o jsonpath='{.status.conditions[?(@.type=="Complete")].status}' \
		2>/dev/null || true)" = "True" ]; then \
		schema_job_complete=1; \
	fi; \
	if [ "$$namespace_exists" -eq 1 ] && \
	   [ "$$kafka_configmap_exists" -eq 1 ] && \
	   [ "$$kafka_controller_exists" -eq 1 ] && \
	   [ "$$kafka_broker_exists" -eq 1 ] && \
	   [ "$$kafka_service_exists" -eq 1 ] && \
	   [ "$$postgres_secret_exists" -eq 1 ] && \
	   [ "$$postgres_headless_service_exists" -eq 1 ] && \
	   [ "$$postgres_statefulset_exists" -eq 1 ] && \
	   [ "$$postgres_service_exists" -eq 1 ] && \
	   [ "$$consumer_deployment_exists" -eq 1 ] && \
	   [ "$$deployment_exists" -eq 1 ] && \
	   [ "$$service_exists" -eq 1 ] && \
	   [ "$$metrics_service_exists" -eq 1 ] && \
	   [ "$$postgres_exporter_secret_exists" -eq 1 ] && \
	   [ "$$postgres_exporter_deployment_exists" -eq 1 ] && \
	   [ "$$postgres_exporter_service_exists" -eq 1 ] && \
	   [ "$$dlq_job_complete" -eq 1 ] && \
	   [ "$$topic_job_complete" -eq 1 ] && \
	   [ "$$schema_job_complete" -eq 1 ]; then \
		echo ""; \
		echo "============================================================"; \
		echo " IPFIX: Cluster already deployed"; \
		echo " Cluster ID: $$cluster_id"; \
		echo "============================================================"; \
		echo "[INFO] GoFlow2 Deployment already exists."; \
		echo "[INFO] GoFlow2 Service already exists."; \
		echo "[INFO] GoFlow2 metrics Service already exists."; \
		echo "[INFO] Kafka DLQ topic initialization Job completed."; \
		echo "[INFO] Cluster Kafka topic initialization Job completed."; \
		echo "[INFO] PostgreSQL schema initialization Job completed."; \
		echo "[INFO] PostgreSQL exporter resources already exist."; \
		echo "--> IPFIX: Verifying existing Kafka, PostgreSQL, consumer and GoFlow2 readiness"; \
		$(KUBECTL) rollout status statefulset/"$(IPFIX_KAFKA_CONTROLLER_STATEFULSET)" \
			-n "$(IPFIX_NAMESPACE)" --timeout="$(IPFIX_KAFKA_READY_TIMEOUT)"; \
		$(KUBECTL) rollout status statefulset/"$(IPFIX_KAFKA_BROKER_STATEFULSET)" \
			-n "$(IPFIX_NAMESPACE)" --timeout="$(IPFIX_KAFKA_READY_TIMEOUT)"; \
		$(KUBECTL) exec "$(IPFIX_KAFKA_BROKER_STATEFULSET)-100" \
			-n "$(IPFIX_NAMESPACE)" -- /opt/kafka/bin/kafka-topics.sh \
			--bootstrap-server "$(IPFIX_KAFKA_SERVICE).$(IPFIX_NAMESPACE).svc.cluster.local:9092" \
			--list >/dev/null; \
		$(KUBECTL) rollout status statefulset/"$(IPFIX_POSTGRES_STATEFULSET)" \
			-n "$(IPFIX_NAMESPACE)" --timeout="$(IPFIX_POSTGRES_READY_TIMEOUT)"; \
		$(KUBECTL) rollout status deployment/"$(IPFIX_CONSUMER_DEPLOYMENT)" \
			-n "$(IPFIX_NAMESPACE)" --timeout="$(IPFIX_DEPLOYMENT_TIMEOUT)"; \
		$(KUBECTL) rollout status deployment/"$$deployment_name" \
			-n "$(IPFIX_NAMESPACE)" --timeout="$(IPFIX_DEPLOYMENT_TIMEOUT)"; \
		if [ -n "$(HTTP_PROXY)" ] && [ -n "$(HTTPS_PROXY)" ]; then \
			echo "--> IPFIX: Applying proxy settings to PostgreSQL exporter"; \
			$(MAKE) set-proxy-env \
				TARGET_DEPLOYMENT="$(IPFIX_NAMESPACE):$(IPFIX_POSTGRES_EXPORTER_DEPLOYMENT)"; \
		else \
			echo "[INFO] Proxy settings missing. Skipping proxy configuration."; \
		fi; \
		$(KUBECTL) rollout status deployment/"$(IPFIX_POSTGRES_EXPORTER_DEPLOYMENT)" \
			-n "$(IPFIX_NAMESPACE)" --timeout="$(IPFIX_DEPLOYMENT_TIMEOUT)"; \
		echo "--> IPFIX: Verifying existing Kafka consumer-group assignment"; \
		fastpath_assignment_found=0; \
		fastpath_attempt=1; \
		while [ "$$fastpath_attempt" -le "$(KAFKA_CONSUMER_ASSIGNMENT_RETRIES)" ]; do \
			if $(KUBECTL) exec "$(IPFIX_KAFKA_BROKER_STATEFULSET)-100" \
				-n "$(IPFIX_NAMESPACE)" -- /opt/kafka/bin/kafka-consumer-groups.sh \
				--bootstrap-server "$(IPFIX_KAFKA_SERVICE).$(IPFIX_NAMESPACE).svc.cluster.local:9092" \
				--describe --group ipfix-postgres-consumer \
				| grep -F "ipfix-$$cluster_id" >/dev/null; then \
				fastpath_assignment_found=1; \
				break; \
			fi; \
			if [ "$$fastpath_attempt" -lt "$(KAFKA_CONSUMER_ASSIGNMENT_RETRIES)" ]; then \
				echo "[INFO] Waiting for consumer-group assignment for ipfix-$$cluster_id (attempt $$fastpath_attempt/$(KAFKA_CONSUMER_ASSIGNMENT_RETRIES))."; \
				sleep "$(KAFKA_CONSUMER_ASSIGNMENT_INTERVAL)"; \
			fi; \
			fastpath_attempt=$$((fastpath_attempt + 1)); \
		done; \
		if [ "$$fastpath_assignment_found" -ne 1 ]; then \
			echo "[ERROR] Existing Kafka consumer group has no assignment for ipfix-$$cluster_id." >&2; \
			exit 1; \
		fi; \
		$(MAKE) configure-ipfix-keda; \
		$(KUBECTL) apply -f "$(IPFIX_POSTGRES_EXPORTER_SERVICEMONITOR_MANIFEST)"; \
		$(KUBECTL) apply -f "$(IPFIX_GOFLOW_METRICS_SERVICEMONITOR_MANIFEST)"; \
		$(KUBECTL) apply -f "$(IPFIX_DIR)/grafana/ipfix-pipeline-monitoring-grafanadashboard.yaml"; \
		echo "[INFO] Existing IPFIX workloads were not redeployed."; \
		exit 0; \
	fi; \
	echo ""; \
	echo "--> IPFIX: Cluster is not fully deployed."; \
	echo "--> IPFIX: Missing resources will be created only."; \
	echo ""; \
	echo "============================================================"; \
	echo " IPFIX: Checking shared infrastructure"; \
	echo "============================================================"; \
	if $(KUBECTL) get namespace "$(IPFIX_NAMESPACE)" >/dev/null 2>&1; then \
		echo "[INFO] Namespace $(IPFIX_NAMESPACE) already exists. Skipping."; \
	else \
		echo "--> IPFIX: Creating namespace"; \
		$(KUBECTL) create -f "$(IPFIX_DIR)/goflow/namespace.yaml"; \
	fi; \
	create_if_missing secret "$(IPFIX_POSTGRES_SECRET)" \
		"$(IPFIX_DIR)/postgres/postgres-secret.yaml"; \
	echo ""; \
	echo "============================================================"; \
	echo " IPFIX: Deploying Kafka KRaft infrastructure"; \
	echo "============================================================"; \
	echo "--> IPFIX: Applying Kafka ConfigMap"; \
	$(KUBECTL) apply -f "$(IPFIX_DIR)/kafka/kafka-config.yaml"; \
	echo "--> IPFIX: Applying Kafka controller"; \
	$(KUBECTL) apply -f "$(IPFIX_DIR)/kafka/kafka-controller.yaml"; \
	echo "--> IPFIX: Waiting for Kafka controller readiness"; \
	$(KUBECTL) rollout status \
		statefulset/"$(IPFIX_KAFKA_CONTROLLER_STATEFULSET)" \
		-n "$(IPFIX_NAMESPACE)" \
		--timeout="$(IPFIX_KAFKA_READY_TIMEOUT)"; \
	echo "--> IPFIX: Applying Kafka broker"; \
	$(KUBECTL) apply -f "$(IPFIX_DIR)/kafka/kafka-broker.yaml"; \
	echo "--> IPFIX: Waiting for Kafka broker readiness"; \
	$(KUBECTL) rollout status \
		statefulset/"$(IPFIX_KAFKA_BROKER_STATEFULSET)" \
		-n "$(IPFIX_NAMESPACE)" \
		--timeout="$(IPFIX_KAFKA_READY_TIMEOUT)"; \
	echo "--> IPFIX: Verifying Kafka broker protocol readiness"; \
	$(KUBECTL) exec \
		"$(IPFIX_KAFKA_BROKER_STATEFULSET)-100" \
		-n "$(IPFIX_NAMESPACE)" -- \
		/opt/kafka/bin/kafka-topics.sh \
		--bootstrap-server "$(IPFIX_KAFKA_SERVICE).$(IPFIX_NAMESPACE).svc.cluster.local:9092" \
		--list >/dev/null; \
	echo "--> IPFIX: Kafka broker is responding to Kafka protocol requests"; \
	echo ""; \
	echo "============================================================"; \
	echo " IPFIX: Initializing Kafka topics"; \
	echo "============================================================"; \
	echo "--> IPFIX: Initializing shared DLQ topic"; \
	ensure_job "$(IPFIX_DLQ_JOB)" \
		"$(IPFIX_DIR)/kafka/topic-ipfix-dlq.yaml"; \
	echo ""; \
	echo "--> IPFIX: Initializing topic for cluster $$cluster_id"; \
	ensure_job "$$topic_job_name" "$$topic_file"; \
	echo ""; \
	echo "============================================================"; \
	echo " IPFIX: Deploying PostgreSQL"; \
	echo "============================================================"; \
	create_if_missing service "$(IPFIX_POSTGRES_HEADLESS_SERVICE)" \
		"$(IPFIX_DIR)/postgres/headless-service.yaml"; \
	create_if_missing service "$(IPFIX_POSTGRES_SERVICE)" \
		"$(IPFIX_DIR)/postgres/service.yaml"; \
	create_if_missing statefulset "$(IPFIX_POSTGRES_STATEFULSET)" \
		"$(IPFIX_DIR)/postgres/statefulset.yaml"; \
	echo "--> IPFIX: Waiting for PostgreSQL readiness"; \
	$(KUBECTL) rollout status \
		statefulset/"$(IPFIX_POSTGRES_STATEFULSET)" \
		-n "$(IPFIX_NAMESPACE)" \
		--timeout="$(IPFIX_POSTGRES_READY_TIMEOUT)"; \
	create_if_missing secret "$(IPFIX_POSTGRES_EXPORTER_SECRET)" \
		"$(IPFIX_DIR)/postgres/postgres-exporter-secret.yaml"; \
	ensure_job "$(IPFIX_SCHEMA_JOB)" \
		"$(IPFIX_DIR)/postgres/postgres-schema.yaml"; \
	echo ""; \
	echo "============================================================"; \
	echo " IPFIX: Deploying PostgreSQL exporter"; \
	echo "============================================================"; \
	create_if_missing deployment "$(IPFIX_POSTGRES_EXPORTER_DEPLOYMENT)" \
		"$(IPFIX_DIR)/postgres/postgres-exporter.yaml"; \
	if [ -n "$(HTTP_PROXY)" ] && [ -n "$(HTTPS_PROXY)" ]; then \
		echo "--> IPFIX: Applying proxy settings to PostgreSQL exporter"; \
		$(MAKE) set-proxy-env \
			TARGET_DEPLOYMENT="$(IPFIX_NAMESPACE):$(IPFIX_POSTGRES_EXPORTER_DEPLOYMENT)"; \
	else \
		echo "[INFO] Proxy settings missing. Skipping proxy configuration."; \
	fi; \
	echo "--> IPFIX: Waiting for PostgreSQL exporter readiness"; \
	$(KUBECTL) rollout status \
		deployment/"$(IPFIX_POSTGRES_EXPORTER_DEPLOYMENT)" \
		-n "$(IPFIX_NAMESPACE)" \
		--timeout="$(IPFIX_DEPLOYMENT_TIMEOUT)"; \
	create_if_missing service "$(IPFIX_POSTGRES_EXPORTER_SERVICE)" \
		"$(IPFIX_DIR)/postgres/postgres-exporter-service.yaml"; \
	echo "--> IPFIX: Applying PostgreSQL exporter ServiceMonitor"; \
	$(KUBECTL) apply -f "$(IPFIX_POSTGRES_EXPORTER_SERVICEMONITOR_MANIFEST)"; \
	echo ""; \
	echo "============================================================"; \
	echo " IPFIX: Deploying Kafka consumer"; \
	echo "============================================================"; \
	create_if_missing deployment "$(IPFIX_CONSUMER_DEPLOYMENT)" \
		"$(IPFIX_DIR)/consumer/deployment.yaml"; \
	echo "--> IPFIX: Waiting for Kafka consumer Deployment readiness"; \
	$(KUBECTL) rollout status \
		deployment/"$(IPFIX_CONSUMER_DEPLOYMENT)" \
		-n "$(IPFIX_NAMESPACE)" \
		--timeout="$(IPFIX_DEPLOYMENT_TIMEOUT)"; \
	echo "--> IPFIX: Verifying Kafka consumer-group assignment"; \
	assignment_found=0; \
	attempt=1; \
	while [ "$$attempt" -le "$(KAFKA_CONSUMER_ASSIGNMENT_RETRIES)" ]; do \
		if $(KUBECTL) exec \
			"$(IPFIX_KAFKA_BROKER_STATEFULSET)-100" \
			-n "$(IPFIX_NAMESPACE)" -- \
			/opt/kafka/bin/kafka-consumer-groups.sh \
			--bootstrap-server "$(IPFIX_KAFKA_SERVICE).$(IPFIX_NAMESPACE).svc.cluster.local:9092" \
			--describe \
			--group ipfix-postgres-consumer \
			| grep -F "ipfix-$$cluster_id" >/dev/null; then \
			assignment_found=1; \
			break; \
		fi; \
		if [ "$$attempt" -lt "$(KAFKA_CONSUMER_ASSIGNMENT_RETRIES)" ]; then \
			echo "[INFO] Consumer group has not reported ipfix-$$cluster_id yet. Retry $$attempt/$(KAFKA_CONSUMER_ASSIGNMENT_RETRIES)."; \
			sleep "$(KAFKA_CONSUMER_ASSIGNMENT_INTERVAL)"; \
		fi; \
		attempt=$$((attempt + 1)); \
	done; \
	if [ "$$assignment_found" -ne 1 ]; then \
		echo "[ERROR] Kafka consumer group has not reported an assignment for topic ipfix-$$cluster_id after $(KAFKA_CONSUMER_ASSIGNMENT_RETRIES) attempts." >&2; \
		echo "[ERROR] KEDA ScaledObject will not be applied."; \
		exit 1; \
	fi; \
	echo "--> IPFIX: Consumer group has an assignment for topic ipfix-$$cluster_id"; \
	echo ""; \
	echo "============================================================"; \
	echo " IPFIX: Configuring KEDA autoscaling"; \
	echo "============================================================"; \
	$(MAKE) configure-ipfix-keda; \
	echo ""; \
	echo "============================================================"; \
	echo " IPFIX: Deploying GoFlow2 cluster $$cluster_id"; \
	echo "============================================================"; \
	if [ "$$deployment_exists" -eq 1 ]; then \
		echo "[INFO] GoFlow2 Deployment $$deployment_name already exists. Skipping."; \
	else \
		echo "--> IPFIX: Creating GoFlow2 Deployment"; \
		$(KUBECTL) create -f "$$deployment_file"; \
	fi; \
	echo "--> IPFIX: Waiting for GoFlow2 Deployment"; \
	$(KUBECTL) rollout status \
		deployment/"$$deployment_name" \
		-n "$(IPFIX_NAMESPACE)" \
		--timeout="$(IPFIX_DEPLOYMENT_TIMEOUT)"; \
	if [ "$$metrics_service_exists" -eq 1 ]; then \
		echo "[INFO] GoFlow2 metrics Service $$metrics_service_name already exists. Skipping."; \
	else \
		echo "--> IPFIX: Creating GoFlow2 metrics Service"; \
		$(KUBECTL) create -f "$$metrics_service_file"; \
	fi; \
	echo "--> IPFIX: Applying shared GoFlow2 metrics ServiceMonitor"; \
	$(KUBECTL) apply -f "$(IPFIX_GOFLOW_METRICS_SERVICEMONITOR_MANIFEST)"; \
	if [ "$$service_exists" -eq 1 ]; then \
		echo "[INFO] GoFlow2 Service $$service_name already exists. Skipping."; \
	else \
		echo "--> IPFIX: Creating GoFlow2 Service"; \
		$(KUBECTL) create -f "$$service_file"; \
	fi; \
	echo "--> IPFIX: Applying IPFIX Grafana dashboard"; \
	$(KUBECTL) apply -f "$(IPFIX_DIR)/grafana/ipfix-pipeline-monitoring-grafanadashboard.yaml"; \
	echo ""; \
	echo "============================================================"; \
	echo " IPFIX: Cluster deployment completed successfully"; \
	echo " Cluster ID: $$cluster_id"; \
	echo "============================================================"; \
	echo ""; \
	$(MAKE) status-ipfix

# ----------------------------------------------------------------------------
# Status
# ----------------------------------------------------------------------------

.PHONY: status-ipfix

status-ipfix: ## Show IPFIX workloads, PVCs and recent events
	@echo "--> IPFIX: Deployments, StatefulSets, Services and Jobs"
	@$(KUBECTL) get deployments,statefulsets,services,jobs \
		-n $(IPFIX_NAMESPACE)
	@echo ""
	@echo "--> IPFIX: Pods"
	@$(KUBECTL) get pods -o wide -n $(IPFIX_NAMESPACE)
	@echo ""
	@echo "--> IPFIX: Persistent volume claims"
	@$(KUBECTL) get pvc -n $(IPFIX_NAMESPACE)
	@echo ""

# ----------------------------------------------------------------------------
# Integration Tests
# ----------------------------------------------------------------------------

.PHONY: test-ipfix

test-ipfix: ## Test GoFlow2, Kafka, consumer persistence, and KEDA scaling
	@set -eu; \
	if [ -z "$(CLUSTER_ID)" ]; then \
		echo "[ERROR] CLUSTER_ID is mandatory." >&2; \
		echo "Usage: make test-ipfix CLUSTER_ID=<cluster-id>" >&2; \
		exit 1; \
	fi; \
	if [ ! -r "$(IPFIX_TEST_SCRIPT)" ]; then \
		echo "[ERROR] Integration test script missing or unreadable: $(IPFIX_TEST_SCRIPT)" >&2; \
		exit 1; \
	fi; \
	KUBECTL="$(KUBECTL)" \
	NAMESPACE="$(IPFIX_NAMESPACE)" \
	bash "$(IPFIX_TEST_SCRIPT)" --cluster "$(CLUSTER_ID)"
