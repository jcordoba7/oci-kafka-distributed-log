resource "oci_identity_policy" "function_pull" {
  compartment_id = var.compartment_ocid
  name           = "${local.prefix}-verify-pull${local.suffix}"
  description    = "Allow Functions to read only the verification image repository"
  statements     = ["Allow service FaaS to read repos in compartment id ${var.compartment_ocid} where target.repo.name = 'eventlog/verify-event'"]
}

resource "oci_functions_application" "documents" {
  compartment_id = var.compartment_ocid
  display_name   = "${local.prefix}-documents${local.suffix}"
  subnet_ids     = [oci_core_subnet.net["functions"].id]
  shape          = "GENERIC_X86"
}

resource "oci_logging_log_group" "documents" {
  compartment_id = var.compartment_ocid
  display_name   = "${local.prefix}-documents${local.suffix}"
}

resource "oci_logging_log" "invocations" {
  display_name       = "${local.prefix}-invocations${local.suffix}"
  log_group_id       = oci_logging_log_group.documents.id
  log_type           = "SERVICE"
  is_enabled         = true
  retention_duration = 30
  configuration {
    compartment_id = var.compartment_ocid
    source {
      source_type = "OCISERVICE"
      resource    = oci_functions_application.documents.id
      service     = "functions"
      category    = "invoke"
    }
  }
}

resource "oci_functions_function" "verify" {
  depends_on     = [oci_identity_policy.function_pull, oci_logging_log.invocations]
  application_id = oci_functions_application.documents.id
  display_name   = "${local.prefix}-verify-event${local.suffix}"
  image          = "${var.ocir_host}/${data.oci_objectstorage_namespace.demo.namespace}/eventlog/verify-event:1.1.0"
  config = {
    BUCKET_NAME      = local.invoice_bucket
    BUCKET_NAMESPACE = data.oci_objectstorage_namespace.demo.namespace
  }
  memory_in_mbs      = 256
  timeout_in_seconds = 60
}

resource "oci_identity_policy" "consumer_access" {
  compartment_id = var.compartment_ocid
  name           = "${local.prefix}-ci-function-access${local.suffix}"
  description    = "Consumer instance can invoke the verifier and read its Kafka credentials"
  statements = flatten([for instance in oci_container_instances_container_instance.consumer : [
    "Allow dynamic-group eventlog-ci to use fn-invocation in compartment id ${var.compartment_ocid} where all {request.principal.id = '${instance.id}', target.function.id = '${oci_functions_function.verify.id}'}",
    "Allow dynamic-group eventlog-ci to read secret-bundles in compartment id ${var.compartment_ocid} where all {request.principal.id = '${instance.id}', target.secret.id = '${var.consumer_secret_id}'}"
  ]])
}

output "function_id" { value = oci_functions_function.verify.id }
output "invocation_log_id" { value = oci_logging_log.invocations.id }
