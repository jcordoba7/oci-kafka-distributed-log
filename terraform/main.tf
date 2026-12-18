terraform {
  required_version = ">= 1.5.0"
  required_providers {
    time = {
      source  = "hashicorp/time"
      version = "~> 0.12"
    }
    oci = {
      source  = "oracle/oci"
      version = ">= 7.0, < 9.0"
    }
  }
}

provider "oci" {
  region = var.region
}

data "oci_identity_availability_domains" "ads" {
  compartment_id = var.compartment_ocid
}

locals {
  prefix = var.resource_prefix
  suffix = var.resource_suffix == "" ? "" : "-${var.resource_suffix}"
  ad     = data.oci_identity_availability_domains.ads.availability_domains[0].name
  nets   = { producer = 1, kafka = 2, consumer = 3, functions = 4 }
}

resource "oci_core_vcn" "demo" {
  compartment_id = var.compartment_ocid
  display_name   = "${local.prefix}${local.suffix}"
  cidr_blocks    = ["10.0.0.0/16"]
  dns_label      = "eventlog"
}

resource "oci_core_internet_gateway" "igw" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.demo.id
  display_name   = "${local.prefix}-igw${local.suffix}"
}

resource "oci_core_nat_gateway" "nat" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.demo.id
  display_name   = "${local.prefix}-nat${local.suffix}"
}

resource "oci_core_route_table" "routes" {
  for_each       = { producer = oci_core_internet_gateway.igw.id, consumer = oci_core_nat_gateway.nat.id }
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.demo.id
  display_name   = "${local.prefix}-rt-${each.key}${local.suffix}"
  route_rules {
    destination       = "0.0.0.0/0"
    destination_type  = "CIDR_BLOCK"
    network_entity_id = each.value
  }
}

resource "oci_core_security_list" "rules" {
  for_each       = local.nets
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.demo.id
  display_name   = "${local.prefix}-sl-${each.key}${local.suffix}"

  dynamic "egress_security_rules" {
    for_each = each.key == "functions" ? [] : [1]
    content {
      protocol    = "all"
      destination = "0.0.0.0/0"
    }
  }

  dynamic "ingress_security_rules" {
    for_each = each.key == "kafka" ? [local.nets.producer, local.nets.consumer] : []
    content {
      protocol = "6"
      source   = cidrsubnet("10.0.0.0/16", 8, ingress_security_rules.value)
      tcp_options {
        min = 9092
        max = 9093
      }
    }
  }
  dynamic "egress_security_rules" {
    for_each = each.key == "functions" ? [1] : []
    content {
      protocol    = "6"
      destination = "0.0.0.0/0"
      tcp_options {
        min = 443
        max = 443
      }
    }
  }
}

resource "oci_core_subnet" "net" {
  for_each                   = local.nets
  compartment_id             = var.compartment_ocid
  vcn_id                     = oci_core_vcn.demo.id
  display_name               = "${local.prefix}-sn-${each.key}${local.suffix}"
  dns_label                  = each.key
  cidr_block                 = cidrsubnet("10.0.0.0/16", 8, each.value)
  prohibit_public_ip_on_vnic = each.key != "producer"
  route_table_id             = try(oci_core_route_table.routes[each.key == "functions" ? "consumer" : each.key].id, oci_core_vcn.demo.default_route_table_id)
  security_list_ids          = [oci_core_security_list.rules[each.key].id]
}

data "oci_core_images" "ol" {
  compartment_id           = var.compartment_ocid
  operating_system         = "Oracle Linux"
  operating_system_version = "9"
  shape                    = "VM.Standard.E5.Flex"
  sort_by                  = "TIMECREATED"
  sort_order               = "DESC"
}

resource "oci_core_instance" "producer" {
  compartment_id      = var.compartment_ocid
  availability_domain = local.ad
  display_name        = "${local.prefix}-producer${local.suffix}"
  shape               = "VM.Standard.E5.Flex"
  shape_config {
    ocpus         = var.vm_ocpus
    memory_in_gbs = var.vm_ram_gb
  }
  source_details {
    source_type             = "image"
    source_id               = data.oci_core_images.ol.images[0].id
    boot_volume_size_in_gbs = var.vm_disk_gb
  }
  create_vnic_details {
    subnet_id        = oci_core_subnet.net["producer"].id
    assign_public_ip = true
  }
  metadata = { ssh_authorized_keys = trimspace(var.ssh_public_key) }
  lifecycle {
    ignore_changes = [source_details[0].source_id]
    precondition {
      condition     = var.vm_ram_gb >= var.vm_ocpus && var.vm_ram_gb <= 64 * var.vm_ocpus
      error_message = "Selecciona entre 1 y 64 GB por OCPU de la VM."
    }
  }
}

resource "oci_managed_kafka_kafka_cluster_config" "demo" {
  compartment_id = var.compartment_ocid
  display_name   = "${local.prefix}-config${local.suffix}"
  latest_config {
    properties = {
      "log.retention.hours" = "24"
      "num.partitions"      = "3"
    }
  }
}

resource "oci_identity_policy" "kafka_network" {
  compartment_id = var.compartment_ocid
  name           = "${local.prefix}-kafka-network${local.suffix}"
  description    = "Allow OCI Managed Kafka to attach private endpoints in the demo compartment"
  statements = [
    for resource_type in ["subnets", "vnics", "network-security-groups"] :
    "Allow service rawfka to use ${resource_type} in compartment id ${var.compartment_ocid}"
  ]
}

# Allow IAM changes to propagate before Kafka checks subnet access.
resource "time_sleep" "kafka_iam" {
  create_duration = "60s"
  triggers = {
    policy_id = oci_identity_policy.kafka_network.id
    rules     = sha256(jsonencode(oci_identity_policy.kafka_network.statements))
  }
}

resource "oci_managed_kafka_kafka_cluster" "demo" {
  depends_on = [time_sleep.kafka_iam]
  timeouts {
    create = "60m"
    update = "60m"
    delete = "60m"
  }

  compartment_id         = var.compartment_ocid
  display_name           = "${local.prefix}-kafka-demo${local.suffix}"
  cluster_config_id      = oci_managed_kafka_kafka_cluster_config.demo.id
  cluster_config_version = oci_managed_kafka_kafka_cluster_config.demo.latest_config[0].version_number
  cluster_type           = var.brokers >= 3 ? "PRODUCTION" : "DEVELOPMENT"
  coordination_type      = "KRAFT"
  kafka_version          = "4.0.0"
  access_subnets {
    subnets = [oci_core_subnet.net["kafka"].id]
  }
  broker_shape {
    node_shape          = "VM.Standard.E5.Flex"
    node_count          = var.brokers
    ocpu_count          = var.broker_ocpus
    storage_size_in_gbs = var.broker_disk_gb
  }
}

moved {
  from = oci_container_instances_container_instance.consumer
  to   = oci_container_instances_container_instance.consumer[0]
}

resource "oci_container_instances_container_instance" "consumer" {
  count                    = var.consumer_count
  compartment_id           = var.compartment_ocid
  availability_domain      = local.ad
  display_name             = count.index == 0 ? "${local.prefix}-consumer${local.suffix}" : "${local.prefix}-consumer-${count.index + 1}${local.suffix}"
  shape                    = "CI.Standard.E4.Flex"
  container_restart_policy = "ALWAYS"
  shape_config {
    ocpus         = var.ci_ocpus
    memory_in_gbs = var.ci_ram_gb
  }
  vnics {
    subnet_id             = oci_core_subnet.net["consumer"].id
    is_public_ip_assigned = false
  }
  containers {
    display_name = "consumer${local.suffix}"
    image_url    = "${var.ocir_host}/${data.oci_objectstorage_namespace.demo.namespace}/eventlog/consumer:1.1.0"
    environment_variables = {
      DEPLOY_REGION      = var.region
      KAFKA_TOPIC        = "events.v1"
      KAFKA_GROUP_ID     = "eventlog-consumer-group"
      KAFKA_BOOTSTRAP    = one([for listener in oci_managed_kafka_kafka_cluster.demo.kafka_bootstrap_urls : listener.url if listener.name == "saslext"])
      CONSUMER_SECRET_ID = var.consumer_secret_id
      FUNCTION_ID        = oci_functions_function.verify.id
      FUNCTION_ENDPOINT  = oci_functions_function.verify.invoke_endpoint
    }
  }
  lifecycle {
    precondition {
      condition     = var.ci_ram_gb >= var.ci_ocpus && var.ci_ram_gb <= 64 * var.ci_ocpus
      error_message = "Selecciona entre 1 y 64 GB por OCPU del contenedor."
    }
  }
}

output "producer_ip" { value = oci_core_instance.producer.public_ip }
output "kafka_endpoints" { value = oci_managed_kafka_kafka_cluster.demo.kafka_bootstrap_urls }
output "subnets" { value = { for k, v in oci_core_subnet.net : k => v.id } }
output "consumer_id" { value = oci_container_instances_container_instance.consumer[0].id }
output "consumer_ids" { value = oci_container_instances_container_instance.consumer[*].id }
